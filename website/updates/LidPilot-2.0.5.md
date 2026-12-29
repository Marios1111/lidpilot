<!-- sparkle-sign-warning:
IMPORTANT: This file was signed by Sparkle. Any modifications to this file requires updating signatures in appcasts that reference this file! This will involve re-running generate_appcast or sign_update.
-->
## 2.0.5

- Agent Tasks tracks overlapping turns and subtasks more reliably when
  their events arrive out of order. An expired task needs fresh evidence
  of work before it can keep your Mac awake again.
- If battery limits block a closed-lid task, LidPilot turns off Agent
  Tasks. A separate screen timer can continue if it is still safe. Turn
  Agent Tasks back on when conditions allow.
- Routine task renewals no longer fill the event history with identical
  messages. The `lidpilot run` wrapper returns sooner when a short command
  ends and wakes the processor less often while it waits.
- Hook setup preserves other commands and leaves unchanged files alone.
  Settings explains how to retry the local connection.
- Fixed keyboard focus in Settings, improved accessibility for shortcuts
  and restored saved end times without extending them.
- Repairing or removing an enabled helper now requires a fresh check
  that LidPilot is Off. Updates wait until Agent Tasks and cleanup are
  finished. Updated Sparkle to 2.11.1.

Agent Tasks remains experimental. The last attended Mac test was on
2.0.4 RC1. Physical lid and power checks were not repeated for 2.0.5.

