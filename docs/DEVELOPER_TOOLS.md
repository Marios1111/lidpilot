# Developer tools and workload sessions

**LidPilot 2** supports manual sessions, supervised commands and opt-in
agent events.
V2.1 rules/schedules and V2.2 Shortcuts/URL automation are separate roadmap work.

## Enable the CLI

Open LidPilot, finish the welcome screen, then enable **Settings → Command
Line → Allow local CLI control**. This permits programs running as your macOS
user to request the same actions as the app. The app must remain running.
Closed-lid modes still require the signed helper's normal approval and a safe,
open-lid starting state. The CLI never runs privileged commands.

Use **Install CLI in a Folder…** to select an existing, user-owned bin directory,
or invoke the bundled tool explicitly:

```sh
"/Applications/LidPilot.app/Contents/MacOS/lidpilot-cli" install --directory "$HOME/.local/bin"
lidpilot status --json
lidpilot start --mode display --for 2h
lidpilot start --mode smart --for 4h
lidpilot stop
lidpilot diagnostics --output ./lidpilot-report.json
```

Create your bin directory first if necessary; add it to PATH yourself if wanted.
Installation creates only a `lidpilot` symlink, refuses to overwrite anything,
and never edits shell configuration. `lidpilot uninstall --directory <folder>`
removes only a link to this executable. Export refuses to replace an existing
report. The embedded name differs from `LidPilot` beyond case so both executables
work on ordinary macOS volumes.

Start uses the app's manual request. Changing its mode preserves an active
deadline; starting after expiry creates a fresh deadline. Supported duration
suffixes are `s`, `m`, `h`, and `d`, with a seven-day manual maximum.

Status and control replies use JSON `schemaVersion: 1`, numeric `code`, message,
and status. Status separates requested/effective mode, manual request, observed
power sample, helper read-back, assertion state, workload records, last confirmed
operation, next step, app version/build, and sample time. Absent optional fields
are omitted. Exported dates are ISO 8601. A successful read of status does not
mean every reported observation is known or every task is protected.

| Exit | Meaning |
| --- | --- |
| 0 | Action confirmed, or query completed; inspect the reported phase |
| 64 | Invalid input or unsupported schema/event |
| 69 | App/control endpoint unavailable |
| 73 | Ownership, installation destination, or file conflict |
| 75 | Outcome or cleanup not verified; inspect status before retrying |
| 77 | Welcome/helper approval required |
| 78 | Safety, update, recovery, disarmed hooks, or expired protection blocks the action |

## Keep awake for a command

```sh
lidpilot run --mode closed -- make test
lidpilot run --mode display --for 2h -- /usr/bin/python3 long_job.py
```

Protection must be confirmed before the command is launched. Output and stdin
remain attached to the command. The wrapper preserves its exit status, forwards
INT/TERM/HUP/QUIT, supports foreground terminal input and suspension/resumption,
and waits for children in its process group after the initial command exits.
Children that deliberately detach into another process group/session are outside
the wrapper's scope; supervise them separately or use a manual timer.

The default maximum is eight hours; `--for` accepts one minute through 24 hours.
The wrapper sends heartbeats every ten seconds; missing heartbeats release its
hold after 60 seconds. Safety or Turn Off can end protection while the command
continues. A warning reports lost protection; LidPilot never kills the workload
to enforce a power policy. Once a child launches, `run` returns the child status,
including `128 + signal` for signal termination, even if cleanup needs attention.

## Agent hooks (experimental)

Adapters are pinned to **Codex 0.154.0** and **Claude Code 2.1.112**. Their
allowlisted event fixtures are tested; complete live G6 acceptance is not yet
established. Check your installed version before opting in. Do not assume newer
agent versions or the desktop app expose the same payloads.

### Set up from the app (recommended)

1. Choose **Set Up Agent Tasks…** or **Manage Agent Tasks…** in the menu bar panel. This opens the dedicated
   **Settings → Agent Tasks** page directly.
2. Click **Connect Codex**. LidPilot adds its handlers to `~/.codex/hooks.json`
   and enables the existing same-user local control connection. No `PATH`, shell
   profile, CLI symlink, agent permission, or trust setting is changed. Existing
   hooks are preserved. For a custom `CODEX_HOME`, use **Choose Folder…** in
   the Codex row before connecting. A manual session lets
   you choose the folder. Finish sessions and turn off Agent Tasks before
   editing hooks. Wait for any update to finish.

   If `hooks.json` links directly to an existing JSON file inside that folder,
   Settings asks you to confirm the destination. Check that you control it
   and that its manager allows local changes. A manager update may undo the
   connection. Use **Refresh** to check. The link and target must be yours,
   with no extra links, writable group/other permissions on the target or
   intervening directories, or linked directories. The CLI declines linked
   edits because it cannot confirm the destination.
3. Review and trust the hooks in Codex. New or changed non-managed hooks do not
   run until Codex trusts them. If the desktop build has no hook-review UI, the
   documented `/hooks` browser in Codex CLI can review the same configuration.
   Start a new local turn after setup; do not assume an already-running turn
   has adopted the new configuration.
4. Switch **Agent Tasks** on in the menu bar before starting that turn. **On ·
   waiting for first event** means monitoring is enabled, not that the Mac is
   protected. A confirmed task shows **keeping Mac awake** and its source/state.

**Hooks installed** is a configuration check, not a claim that Codex has trusted
or delivered those hooks. Settings shows the last received event for the current
monitoring period. The connection remains experimental until the complete live
G6 checklist passes on the relevant desktop/CLI build. Remote and cloud tasks
are not monitored by the local connection.

**Remove Connection** removes only LidPilot's marked handlers. **Repair
Connection** points them at the current app location and version. Both require
LidPilot to be Off. If local control was disabled separately, **Enable Local
Connection** restores it without rewriting hooks. If the listener failed to
open, close any other copy of LidPilot after its sessions finish. Choose
**Retry Local Connection** to reconnect using the existing hooks. Unreadable or partial
configurations are reported instead of being called connected. Use **Refresh**
after external edits. The app never automatically approves provider hooks.

The agent switch releases only agent requests; the main **Turn Off All Requests**
button also ends manual and command sessions. **Show Agent Tasks in the menu bar**
can hide the controls while off; enabled monitoring always stays visible.
Claude Code setup uses the Claude Code row on the same page.

### Command-line setup (optional)

For an existing configuration directory, install only the integration you use:

```sh
lidpilot hooks install codex --config "$HOME/.codex/hooks.json" --adapter-version 0.154.0
lidpilot hooks install claude --config "$HOME/.claude/settings.json" --adapter-version 2.1.112
lidpilot tasks arm
```

The user configuration locations and trust/enablement requirements are described
in the official [Codex hooks documentation](https://developers.openai.com/codex/hooks)
and [Claude Code hooks reference](https://code.claude.com/docs/en/hooks).
Provider trust review or an administrator disabling hooks can prevent delivery;
LidPilot does not change those policies. Restart the agent after editing hooks
when that version requires it.

The installer adds marked command handlers and preserves unrelated JSON keys and
existing handlers. It checks paths and file identity and serializes LidPilot
edits to the same folder. Close other editors before saving. External tools can
ignore the advisory lock and race the final replacement. The installer does
not arm hooks, start an agent, edit TOML, or install a shell startup script.
Remove just LidPilot's handlers with the matching command:

```sh
lidpilot tasks disarm
lidpilot hooks remove codex --config "$HOME/.codex/hooks.json" --adapter-version 0.154.0
lidpilot hooks remove claude --config "$HOME/.claude/settings.json" --adapter-version 2.1.112
```

Hook handlers return neutral `{}` and exit zero, including when LidPilot is
unavailable. They never grant approval or request continuation. Input is capped
at 1 MiB with a 0.75-second input deadline; local IPC has a 0.5-second timeout.
Only event name, opaque identifiers, pinned adapter version, receipt time, and
bounded outcome metadata survive projection. Prompts, messages, tool arguments,
working directories, and transcript paths are discarded; transcripts are never
opened. Command arguments are not sent to the app either.

Codex's correlated Stop settles for three seconds; continued work resumes that
turn's request within its original maximum. Waiting uses a configurable grace
(30 seconds–10 minutes, default two minutes). A parent ending does not cancel an
active subtask. Session disconnect/cancel is unknown, never success.

Parallel child hooks can arrive out of order. LidPilot can accept a delayed
first start if it names both the child and turn, the matching parent is still
working under a confirmed live hold, and no wait, stop or cancellation intervened.
Until the parent’s first activation succeeds, a late child cannot extend that
request. An unrelated timer change preserves an already confirmed parent.
Missing or ambiguous events do not prove that a new child is working.
The usual admission checks, replay limits and original parent deadline apply.

**Claude limitation:** main-turn Stop, failure, and waiting signals without a
turn ID cannot safely distinguish an older turn from a newer prompt. Those
signals do not end or shorten the newest turn. Its last confirmed work state
expires as unknown at the missing-event limit (one–30 minutes, default 15).
Subtask IDs are correlated to their original turn. Use a manual timer when
predictable protection is needed; this limitation keeps the adapter experimental.

## One policy, independent requests

A manual lecture, command, and agent tasks may overlap. Each keeps its own mode,
deadline, state and identity. Finishing a build releases only that build. The app
combines display and closed-lid needs; its system and display assertion timeouts
are independent. Waiting and missing events never imply successful completion.
Optional notifications distinguish confirmed command exit from an agent turn
ending and mention remaining requests or unverified cleanup.

Turn Off, an unsafe active policy, sleep/session change and quitting release
requests. If a new or resumed agent task is blocked on battery, monitoring
switches off. A separate manual session or supervised command can continue
while its own policy remains safe. If the only issue is trying to start with
the lid already closed, a safe existing closed-lid session continues.
Re-arm only after resolving the warning.
Launch and updates always start Off with hooks disarmed. At most 128 task records and 512 remembered task
identities are admitted per active period; capacity exhaustion asks for Stop and
explicit re-arm instead of evicting active work.

## Shortcuts, diagnostics and updates

Settings → Shortcuts starts with no assignments. Choose a key with Command plus
another modifier, or Control + Option. Conflicts preserve the previous shortcut;
Clear unregisters it. No Accessibility permission or keystroke monitoring is used.
Actions open the panel, toggle Start/Turn Off, or choose a mode through the same
coordinator.

Settings → Diagnostics shows the last confirmed operation, observation time and
next recovery step. Copy Status and export stay local. Review opaque workload
identifiers, timestamps and power state before sharing a report.

Settings → Updates selects **Sparkle**, **Homebrew**, or **Manual**.
Sparkle is the default regardless of install location. Saved choices persist.
Selecting Homebrew or Manual disables Sparkle checks and installation.
Choosing Sparkle restores its saved check preference. For a
[Homebrew upgrade](HOMEBREW.md#update-with-homebrew) from 2.0.6 onward,
choose **Copy Command & Quit** and run the copied command in Terminal after
the app exits. Hooks and the CLI link stay in place. The app cannot veto
another process replacing its bundle. See [verification](VERIFICATION.md) for signed-helper, deadline, crash cleanup
and upgrade evidence.
