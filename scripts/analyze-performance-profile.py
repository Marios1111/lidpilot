#!/usr/bin/env python3
"""Analyze local profiling-only unified logs against the unchanged CPU recorder."""
import argparse
import collections
import datetime
import json
import math
from pathlib import Path


def counter(value, positive=False):
    if type(value) is not int or not (int(positive) <= value < 2**64):
        raise ValueError('Invalid or missing unsigned profiling counter')
    return value


def finite(value):
    if type(value) not in (int, float) or not math.isfinite(value):
        raise ValueError('Invalid profiling timestamp or measurement')
    return value


def analyze(log_path, measurement, app_pid, helper_pid):
    if counter(app_pid, True) == counter(helper_pid, True):
        raise ValueError('App and helper PIDs must be distinct')
    duration = finite(measurement['durationSeconds'])
    if duration < 599.5:
        raise ValueError('A full 600-second installed measurement is required')
    start = datetime.datetime.fromisoformat(measurement['startedAt'].replace('Z', '+00:00')).timestamp()
    start = finite(measurement.get('startedAtUnixSeconds', start))
    end = finite(start + duration)
    if 'endedAtUnixSeconds' in measurement and abs(finite(measurement['endedAtUnixSeconds']) - end) > 0.25:
        raise ValueError('Wall clock changed during the measurement; log window is uncertain')
    events = []
    for line in Path(log_path).read_text().splitlines():
        if not line.strip() or line.startswith('Filtering the log data using '):
            continue
        envelope = json.loads(line)
        if envelope.get('subsystem') != 'com.lidpilot.profile':
            continue
        event = json.loads(envelope['eventMessage'])
        if event.get('schema') != 1:
            raise ValueError('Unsupported trace schema')
        if event['pid'] in (app_pid, helper_pid):
            counter(event['pid'], True)
            counter(event['seq'], True)
            finite(event['wall_time'])
            events.append(event)
    if not events:
        raise ValueError('No target profiling events; cannot infer zero activity')
    gaps = []
    window = [e for e in events if start <= e['wall_time'] <= end]
    for pid in (app_pid, helper_pid):
        if not any(e['pid'] == pid for e in window):
            raise ValueError(f'No profiling events for PID {pid} inside the measurement window')
        seq = sorted(e['seq'] for e in events if e['pid'] == pid)
        gaps.extend({'pid': pid, 'previous': a, 'next': b} for a, b in zip(seq, seq[1:]) if b != a + 1)
    counts = collections.Counter(e['event'] for e in window)
    origins = collections.Counter('/'.join(str(e.get(k, '-')) for k in ('event', 'source', 'stage', 'direction', 'op')) for e in window)
    paths = collections.defaultdict(lambda: {'calls': 0, 'duration_ns': 0, 'child_user_us': 0, 'child_system_us': 0})
    for e in window:
        if e['event'] != 'pmset_span_end':
            continue
        key = f"{e.get('operation', 'unknown')}/{e.get('caller', 'unknown')}/{e.get('callsite', 'unknown')}"
        row = paths[key]
        row['calls'] += 1
        if e.get('result') != 'success' or e.get('reaped_child_cpu_complete') is not True:
            raise ValueError('Failed or incompletely accounted command span; cannot produce complete attribution')
        row['duration_ns'] += counter(e['duration_ns'])
        row['child_user_us'] += counter(e['reaped_child_user_us'])
        row['child_system_us'] += counter(e['reaped_child_system_us'])
    beginnings, endings = {}, {}
    for event in events:
        if event['event'] not in ('pmset_span_begin', 'pmset_span_end'):
            continue
        spans = beginnings if event['event'] == 'pmset_span_begin' else endings
        sid = event['span_id']
        if not isinstance(sid, str) or not sid or sid in spans:
            raise ValueError('Invalid or duplicate command span')
        spans[sid] = event
    boundary = []
    paired = beginnings.keys() & endings.keys()
    for sid in sorted(paired):
        first, last = beginnings[sid], endings[sid]
        if (any(first[k] != last[k] for k in ('pid', 'operation', 'callsite')) or
                first.get('caller') != last.get('caller') or first['seq'] >= last['seq'] or
                first['wall_time'] > last['wall_time']):
            raise ValueError('Inconsistent command span attribution')
        if first['wall_time'] < start <= last['wall_time'] or first['wall_time'] <= end < last['wall_time']:
            boundary.append(sid)
    unmatched = [e['span_id'] for e in window if e['event'] in ('pmset_span_begin', 'pmset_span_end')
                 and e['span_id'] not in paired]
    for row in paths.values():
        row['calls_per_minute'] = row['calls'] * 60 / duration
        row['child_cpu_percent_of_one_core'] = (row['child_user_us'] + row['child_system_us']) / 1e6 / duration * 100
    factor = counter(measurement['machTimebaseNumerator'], True) / counter(measurement['machTimebaseDenominator'], True) / 1e9 / duration * 100
    split = {}
    for target in measurement['cpuByTarget']:
        pid = counter(target['pid'], True)
        if pid not in (app_pid, helper_pid):
            raise ValueError('Unexpected CPU measurement PID')
        role = 'app' if pid == app_pid else 'helper'
        if role in split:
            raise ValueError('Duplicate CPU measurement PID')
        split[role] = (counter(target['ownUserTicks']) + counter(target['ownSystemTicks'])) * factor
        split[role + '_reaped_children'] = (counter(target['reapedChildUserTicks']) + counter(target['reapedChildSystemTicks'])) * factor
    if len(split) != 4:
        raise ValueError('Both app and helper CPU measurements are required')
    total = finite(measurement['cpuPercentOfOneCoreIncludingReapedChildren'])
    if total < 0 or not math.isclose(sum(split.values()), total, rel_tol=1e-9, abs_tol=1e-12):
        raise ValueError('CPU breakdown does not match aggregate measurement')
    return {'duration_seconds': duration, 'cpu_percent_of_one_core': split,
            'total_cpu_percent': measurement['cpuPercentOfOneCoreIncludingReapedChildren'],
            'event_origins': dict(origins), 'event_counts': dict(counts), 'events_per_minute': {k: v * 60 / duration for k, v in counts.items()},
            'pmset_by_path': dict(paths), 'sequence_gaps': gaps,
            'counts_complete': not gaps and not unmatched and not boundary, 'boundary_spans': boundary, 'unmatched_spans': unmatched,
            'limitations': ['Profiling instrumentation overhead is included.',
                           'Commands crossing the window boundary need manual reconciliation.',
                           'No events before/after the measurement window must be checked against capture start/end.',
                           'Child command CPU is a separate getrusage measurement; compare it with recorder child counters.']}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log'); parser.add_argument('measurement')
    parser.add_argument('--app-pid', type=int, required=True)
    parser.add_argument('--helper-pid', type=int, required=True)
    args = parser.parse_args()
    try:
        report = analyze(args.log, json.loads(Path(args.measurement).read_text()), args.app_pid, args.helper_pid)
        print(json.dumps(report, indent=2, sort_keys=True))
    except (ValueError, KeyError, OSError, TypeError, OverflowError) as error:
        parser.exit(1, f'Profile analysis failed: {error}\n')
