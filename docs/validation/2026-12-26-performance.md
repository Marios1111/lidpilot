# Performance investigation · December 26, 2026

**Decision.** Keep event-driven command supervision, cheaper diagnostic
loading, suppression of repeated successful renewals, the early exit for
disarmed hooks, the smaller CLI and compact hook replies. Short supervised
commands returned about 32 times faster. Logging one activation and 24
routine renewals took 13–23 times less elapsed time in a file-backed trial.
The result is specific to waiting for a process group. Startup was similar.
Hook latency varied with concurrency. There is no measured whole-app
speedup or battery-life estimate.

[Measurements and sample counts](evidence/2026-12-26-measurements.json)
include both directions of the comparisons and the results that slowed down.
[Installed acceptance procedure](../PERFORMANCE.md) and
[release status](../VERIFICATION.md) describe separate gates.

## What was measured

Apple silicon, 10 cores, arm64, macOS 27.3 (26C60), Xcode 27 (27A5252f),
Swift 6.4. One host with other work running. Scheduling load varied
substantially. Measurements use a monotonic timer. P95 is the observation at
rank ⌈0.95 n⌉. Medians use the mean of the two middle observations for even
samples. Small samples and sub-millisecond differences warrant caution.

* The starting source was `8b6effb`. Focused Swift harnesses compiled the
  relevant source with `swiftc -O`. Measurements begin inside the harness.
* Native comparisons used ad hoc Debug builds with separate temporary homes,
  UUID preview sockets, mock sensors, assertions, journals and helper. The
  baseline included the Debug socket isolation from `8de3df8`. Candidate
  builds also included the relevant changes up to each trial and draft
  helper settings. Binary hashes in the JSON identify the comparison builds.
  A visible preview costs more than a hidden menu-bar app. CLI launch, IPC
  and response are included in hook wall time.
* Resource windows use `scripts/measure-performance.swift`. CPU percentages
  refer to one core, including reaped children. Physical footprint is sampled.
  Peak RSS for a single CLI uses Darwin `wait4` and is a different measure.
  The external CLI driver is outside the preview app's process tree.
  Energy values are the reported process nanojoule deltas. Zero package-idle
  counts may reflect unavailable accounting. No AC or battery changes were
  induced. No energy counter is converted into hours of battery life.

## Command supervision

A short command could finish immediately while its supervisor waited out
a 100 ms poll. With `a74657c`, a suspended child gets both a SIGCHLD watch
and an exit notification before resume. The supervisor still uses
`waitpid` for actual status. A surviving process group or unavailable event
queue retains the bounded poll. Heartbeats and signal forwarding remain.

The exploratory trial ran 24 invocations of `/usr/bin/true` per variant
after a warmup. Median spawn-through-return took 105.57 ms for polling,
3.37 ms for a Dispatch exit source with a 100 ms timeout, 2.75 ms for both
kernel events and 1.80 ms with the signal alone. Dispatch retained the
periodic wakeup and detected terminal suspension on the timeout. The
dual watch kept direct exit notification alongside suspension handling.
The final implementation was measured again.

| Measurement | Original | Changed |
| --- | ---: | ---: |
| Spawn to process group exit, median | 104.752 ms | 3.309 ms |
| Spawn to process group exit, p95 | 105.897 ms | 4.037 ms |
| Waiting CPU | 0.016254% | 0.000725% |
| Interrupt wakeups per second | 9.412 | 0.083 |
| Mean physical footprint | 1.891 MiB | 1.907 MiB |
| Reported energy per 12 s window | 603,210 nJ | 38,658 nJ |
| Time of first heartbeat | 10.036 s | 10.010 s |

Exit measurements ran two A–B–B–A series, 17 invocations per batch with
the first dropped, 64 retained per version. Waiting measurements are
medians of three 12-second windows per version supervising `/bin/sleep 13.5`.
The small counters have limited precision. Every window included a heartbeat.
Behavior checks covered normal and missing commands, nonzero exit, signal
exit, a descendant outliving its parent, terminal suspension and resume.
The speed difference does not shorten a running command or its safety lease.

## Diagnostic history

Opening a history applied all redaction expressions to each entry.
`486c522` first checks for the bytes required by at least one expression.
Matching candidates still run the original sequence. The same length,
control-character and persistence boundaries apply. A change to a pattern
must preserve its necessary delimiter or update the fast path.

| Seed entries | Operation | Original median / p95 | Changed median / p95 |
| ---: | --- | ---: | ---: |
| 80 | Open | 2.987 / 3.727 ms | 0.484 / 0.602 ms |
| 2,000 | Open | 65.266 / 83.480 ms | 7.621 / 8.441 ms |
| 2,000 | Refresh | 0.103 / 0.266 ms | 0.095 / 0.141 ms |
| 2,000 | Append and persist | 8.073 / 9.990 ms | 7.458 / 8.582 ms |

Two A–B–B–A series per size used a new seeded file per batch, nine
open/refresh/append cycles each and 32 retained observations per version.
Entries used ordinary state messages with a fixed date. The 80-entry file
grew during each batch, and the 2,000-entry file stayed at its cap. Reopening
a file can benefit from the OS cache. The exploratory per-pattern check
took 11.38–12.91 ms to open a full history, compared with 8.19–9.76 ms
for one initial check. The later paired trial measured an 8.56-fold
improvement on ordinary full histories. A corpus of 12,229 strings tested
at 80 and 400 characters produced byte-identical output. It included
combining marks, non-ASCII text, delimiters, long strings and truncated
fields. This establishes equivalence on that corpus only.

### Keeping transitions visible under load

Twenty-four renewals used to fill the whole 50-row diagnostic window with
copies of the first power check and its result. At `a30c845`, only a
renewal of the same active, unexpired policy can defer an identical check.
Matching success drops that repeated pair. A different outcome, interruption
or error retains the check in order with its original time. The helper
still receives the events and renewals.

| Existing rows | Elapsed ms | CPU ms | Logical write counter | Footprint at end, MiB | Reported energy, million nJ |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 55.06 → 4.19 | 47.18 → 3.76 | 829,440 → 32,768 | 3.30 → 2.64 | 33.66 → 3.37 |
| 80 | 122.19 → 5.81 | 60.56 → 4.63 | 1,050,624 → 53,248 | 3.42 → 2.97 | 49.85 → 3.73 |
| 2,000 | 531.61 → 23.39 | 371.73 → 17.57 | 14,002,176 → 561,152 | 6.48 → 6.06 | 360.96 → 18.36 |

These are medians for the entire 25-pair operation, six fresh processes
per implementation and seed size in three A–B–B–A series. The optimized
Swift harness used the two versions of `DiagnosticsStore.record` and a
disposable file. Setup and the final reload were outside the timed interval.
The first pair was always written. Each run checked the recent list against
the persisted file and reloaded a subsequent check, stop and battery pause.
Logical writes are the Darwin process counter, with no estimate of bytes
written to the physical drive. CPU time used the host Mach timebase.

In the separate app and CLI test the workload generation moved from 2 to
26 in both builds. History fell from 50 rows to 2. A run with two previous
manual sessions and 31 tool events retained all ten expected rows. The
unpaired socket samples took 23.98 → 54.27 ms per hook at the median.
A second candidate sample with accessibility observation took 28.99 ms.
This illustrates the variability of whole-process timing. The logging
ratio applies only to the file-backed operation.

## CLI and Agent Tasks

### Ignored events

`525255b` returns immediately for a disarmed hook before updating UI state
or refreshing helper status. The hooks below hit a visible preview with
zero workloads and no activation. Each version ran 48 events in 12 seconds
twice, with baseline first and then second. The pair also includes other
candidate changes such as CLI linking, so it represents the combined build.

| Per-window measurement | Original A / B | Candidate A / B |
| --- | ---: | ---: |
| App CPU | 0.795 / 0.815% | 0.163 / 0.164% |
| App interrupt wakeups per second | 4.33 / 5.33 | 4.25 / 4.16 |
| App mean physical MiB | 43.55 / 43.34 | 43.95 / 43.44 |
| App energy, million nJ | 251.93 / 258.46 | 43.95 / 44.13 |
| Median CLI wall ms | 11.31 / 11.21 | 7.86 / 7.83 |
| Median CLI CPU ms | 5.38 / 5.29 | 5.10 / 5.10 |

### Smaller CLI and bounded replies

An optimized relink trial compared the original Cocoa umbrella, omitting
that link and stripping unused dynamic libraries. Both changes reduced
median peak RSS on `--help` from 6.19 to 5.25 MiB. `17ef355` removes
only the redundant CLI link. In separate paired Debug hook calls to the
same preview, median peak RSS fell from 7.20 to 6.25 MiB disarmed and
from 7.25 to 6.36 MiB armed. Median elapsed time changed from 6.94 to
6.68 ms and 22.34 to 21.42 ms respectively, 24 observations per cell.

`a2ce3d3` lets the bundled CLI request a hook receipt without a full
workload list. The default reply and explicit status queries retain full
data. Old requests, the new option and ignored events have IPC coverage.
A Release codec experiment timed status construction plus JSON encoding
and decoding in a mock session. At 128 workloads the receipt was 88 bytes
and the status 130,297 bytes. Median codec time was 3.75 µs versus
4,145.06 µs. This isolates only the serialization cost.

For end-to-end comparisons both clients hit the same Debug app with a
working mock lease. Each A/B and B/A run alternated first client, discarded
warmups and verified that all 24 events advanced the intended turn. The
table combines the two runs for 24 calls per client per workload.

| Tasks | Wall median ms, full → receipt | Wall p95 ms, full → receipt | CLI CPU median ms | CLI peak RSS median MiB |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 37.61 → 38.14 | 75.32 → 81.00 | 10.03 → 8.69 | 6.39 → 6.19 |
| 8 | 26.38 → 25.61 | 53.54 → 47.80 | 6.61 → 5.81 | 6.45 → 6.16 |
| 32 | 36.31 → 38.49 | 58.21 → 61.43 | 8.80 → 8.04 | 6.67 → 6.19 |
| 128 | 72.27 → 60.21 | 89.46 → 84.30 | 15.23 → 10.21 | 7.31 → 6.18 |

### Startup, overlapping events and visible response

An A–B–B–A launch trial before compact replies used two processes per
build. The median socket time was 21.17 → 21.09 ms. The first status call
completed at 257.59 → 256.56 ms and an accessible Off label was confirmed
at 283.56 → 281.86 ms. Arm took 24.87 → 32.18 ms, the first prompt
36.18 → 34.88 ms, and stop 17.95 → 18.24 ms through CLI completion and
accessibility observation. The 48 subsequent tool events per build had
median CLI latency of 23.50 → 23.01 ms. These are warm launch observations
and upper bounds on when the accessibility label was available. They do
not measure click-to-pixel timing.

Six batches of four parallel children showed 24/24 working after start.
With eight per batch, 46/48 were visible after start and 48/48 after
the first tool event. All 48 finished. The 144 child events had 53.64 ms
median and 66.59 ms p95 wall time. Each batch retained the independent
screen session's original deadline. Disarming cleared agent workloads,
ownership and the simulated lease, and preserved the screen hold. Final
cleanup verified Off.

After `5af2cae`, two more independent six-batch runs each saw 48/48
after start, 48/48 after tool use and 48/48 finished. The 144 child
events in each run took 58.64 / 86.93 ms and 81.60 / 107.08 ms at median /
p95. The improvement is correctness under overlap. The original screen
deadline and final cleanup still passed. Delayed events without the
confirmed working parent or after a stop, wait or cancellation were rejected
in the ordering tests. An integrated launch observed the accessible Off
label at 289.15 ms, arm in 33.49 ms, prompt in 37.95 ms and stop in 26.74 ms.

### Visible preview in four states

Each cell compares one 32-second Debug baseline window with one candidate
window after the workload and logging changes. The builds precede the
final native Copy Status feedback. Each window has eight resource samples.
The visible panel and mock helper run in the same process. One-minute
system load at launch differed substantially, 28.15 versus 14.20. No
causal or statistical confidence is implied for these small differences.

| State | App CPU, % of a core | Interrupt wakeups/s | Mean footprint, MiB | Energy, million nJ |
| --- | ---: | ---: | ---: | ---: |
| Off | 0.0096 → 0.0068 | 0.31 → 0.31 | 41.02 → 41.22 | 1.21 → 1.82 |
| Keep Screen On | 0.346 → 0.196 | 4.16 → 4.03 | 41.50 → 41.88 | 49.81 → 56.76 |
| Keep Mac Running | 0.307 → 0.242 | 3.94 → 4.50 | 39.87 → 40.17 | 59.00 → 75.27 |
| 31 tool events, one per second | 5.201 → 4.805 | 12.31 → 13.09 | 40.86 → 41.13 | 1,228.83 → 1,527.01 |

CPU was lower, while footprint and reported energy were higher in all
four windows. Wakeups rose in two. The separately launched CLI reported
82.55 → 62.60 ms median wall time, 156.22 → 111.89 ms p95 and 15.94 →
11.24 ms median CPU per event. Both runs advanced every sequence, kept
the expected mock hold throughout and ended Off. These short observations
do not establish an overall energy or memory improvement. Measure a
quiet signed installation before claiming one.

## Installed evidence and limits

A read-only 600.005-second sample of the installed 2.0.4 build 24 app
returned 0.1753% CPU, 1.678 interrupt wakeups/s, 666,711,308 reported nJ,
65.66 MiB mean physical footprint and a 163.95 MiB sampled maximum. Two
early samples were elevated. The root helper was inaccessible and the
mode wasn't verified throughout. A later observation found an active hold.
This is unclassified app-only evidence. It cannot certify Off, a particular
mode, combined resource limits or candidate behavior.

The last historical installed result in the [support matrix](../SUPPORT_MATRIX.md)
belongs to RC10. The new build still needs quiet 600-second installed runs
with the app, helper and reaped child CPU, mode verified throughout.
Check ≤1.0% of one core on average, ≤75 MiB combined steady physical
footprint, no sustained runaway and no loss of safety checks. Retain the
0.2% aspirational target and measure the 100 ms UI goal with an event
and render trace. Keep the helper's fresh preflight, read-back, recovery,
lease and watchdog intervals intact.
