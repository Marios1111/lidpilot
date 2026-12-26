#!/usr/bin/env python3
"""Synthetic parser checks, not installed performance evidence."""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
spec = importlib.util.spec_from_file_location('profile_analysis', Path(__file__).with_name('analyze-performance-profile.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class ProfileTests(unittest.TestCase):
    def fixture(self):
        record = {'durationSeconds': 600, 'startedAt': '1970-01-01T00:00:00Z',
                  'machTimebaseNumerator': 1, 'machTimebaseDenominator': 1,
                  'cpuPercentOfOneCoreIncludingReapedChildren': 2000 / 1e9 / 600 * 100,
                  'cpuByTarget': [dict(pid=p, ownUserTicks=100, ownSystemTicks=200,
                                     reapedChildUserTicks=300, reapedChildSystemTicks=400) for p in (10, 20)]}
        events = [dict(schema=1, event='heartbeat', seq=1, pid=10, wall_time=1),
                  dict(schema=1, event='pmset_span_end', seq=1, pid=20, wall_time=2,
                       span_id='s1', operation='read', callsite='reply', duration_ns=1000,
                       result='success', reaped_child_cpu_complete=True,
                       reaped_child_user_us=100, reaped_child_system_us=200)]
        events.insert(1, dict(schema=1, event='pmset_span_begin', seq=1, pid=20, wall_time=1.5,
                              span_id='s1', operation='read', callsite='reply'))
        events[2]['seq'] = 2
        return record, events

    def test_rejects_incomplete_or_contradictory_attribution(self):
        changes = {
            'no app in window': lambda r, e: e[0].update(wall_time=-1),
            'no target in window': lambda r, e: [v.update(wall_time=-1) for v in e],
            'duplicate process': lambda r, e: r['cpuByTarget'].append(r['cpuByTarget'][0]),
            'negative ticks with unchanged total': lambda r, e: r['cpuByTarget'][0].update(ownUserTicks=-1, ownSystemTicks=301),
            'zero denominator': lambda r, e: r.update(machTimebaseDenominator=0),
            'missing result': lambda r, e: e[2].pop('result'),
            'missing child accounting': lambda r, e: e[2].pop('reaped_child_cpu_complete'),
            'invalid duration': lambda r, e: e[2].update(duration_ns=-1),
            'reused span': lambda r, e: e.append(dict(e[2], seq=3, wall_time=3)),
            'wrong owner': lambda r, e: e[2].update(pid=10),
            'different operation': lambda r, e: e[2].update(operation='write'),
        }
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'trace.ndjson'
            for name, change in changes.items():
                with self.subTest(name=name):
                    record, events = self.fixture()
                    change(record, events)
                    p.write_text('\n'.join(json.dumps(dict(subsystem='com.lidpilot.profile', eventMessage=json.dumps(e))) for e in events))
                    with self.assertRaises(ValueError):
                        module.analyze(p, record, 10, 20)

    def test_attribution_and_missing_events(self):
        record, events = self.fixture()
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'trace.ndjson'
            def write():
                p.write_text('Filtering the log data using test predicate\n' + '\n'.join(json.dumps(dict(subsystem='com.lidpilot.profile', eventMessage=json.dumps(e))) for e in events))
            write()
            report = module.analyze(p, record, 10, 20)
            self.assertTrue(report['counts_complete'])
            self.assertEqual(report['pmset_by_path']['read/unknown/reply']['calls_per_minute'], 0.1)
            events[1]['wall_time'] = -0.1
            write()
            boundary_report = module.analyze(p, record, 10, 20)
            self.assertEqual(boundary_report['boundary_spans'], ['s1'])
            self.assertFalse(boundary_report['counts_complete'])
            events[1]['wall_time'] = 1.5
            events[1]['span_id'] = 'missing-end'
            write()
            self.assertFalse(module.analyze(p, record, 10, 20)['counts_complete'])
            events[1]['span_id'] = 's1'
            events.append(dict(schema=1, event='heartbeat', seq=3, pid=10, wall_time=3))
            write()
            self.assertFalse(module.analyze(p, record, 10, 20)['counts_complete'])
            p.write_text('')
            with self.assertRaises(ValueError): module.analyze(p, record, 10, 20)
            record['durationSeconds'] = 60
            with self.assertRaises(ValueError): module.analyze(p, record, 10, 20)

unittest.main()
