# Recovery and cleanup

Recovery is a normal product state, not a hidden best-effort detail. LidPilot
shows Recovery required whenever it cannot prove that its app-scoped
assertions, helper lease, or global sleep override have been released. It does
not mark cleanup successful because a command was attempted.

## States a user can see

| State | Meaning | Allowed next action |
| --- | --- | --- |
| Off | LidPilot has no active session and has verified its own controls are off. | Choose a mode and Start, or leave the Mac to macOS. |
| Starting | Preflight, cleanup, helper approval, or activation is in progress. | Wait, or press Turn Off; the newer generation wins. |
| Active | The requested mode, assertions, and helper lease have passed read-back. | Reconcile, switch mode with the same deadline, or Turn Off. |
| Paused | A safety or deadline condition ended the session. | Correct the condition and explicitly Start again. |
| Unverified | The helper could not confirm status or an external override blocked maintenance. | Refresh helper status in Settings. Keep Screen On remains independent. |
| Recovery required | Ownership or cleanup is uncertain, failed, or pending. | Keep the lid open, stop other controllers, and use explicit recovery. |
| Updating | Installation-capable update work holds the activation barrier. | Complete/cancel the update path; do not start a session. |

## Normal Turn Off and expiry

The coordinator advances its generation, marks the requested/effective mode
inactive, releases display and system assertions, releases the helper lease
when one exists, reads back the resulting state, and only then clears its
ownership hint and deadline. A timer ending follows this same release path. A
late activation reply is ignored because its generation is stale.

If assertion release, helper release, read-back, or journal cleanup fails, the
phase becomes Recovery required. The app keeps the recovery hint so a later
launch checks cleanup before allowing new activation.

## Repair or remove the helper

Keep the lid open, disarm Agent Tasks and finish any sessions first. Both
actions recheck local cleanup after confirmation. If the helper is enabled,
LidPilot asks it for a fresh reading. The sleep override must be off, with
no lease, ownership or pending recovery. A stale Off reading cannot authorize
removal. Neither action clears another controller's override.

If the helper is unavailable, leave the app installed. Check its approval in
Login Items & Extensions, then choose **Refresh** in **Helper & Recovery**.
Enable remains available for an unregistered helper. Resolve any recovery
warning before trying again.

## App disconnect or crash

Built-in brightness restoration has its own bounded same-user record, saved
before Follow Lid dims the display. Normal reopen/Stop/expiry/safety/update/Quit
restores the saved brightness unless a newer nonzero adjustment is observed.
Failed restoration remains Recovery and is retried on launch or explicit
recovery. An app crash can leave zero brightness until relaunch/recovery or a
manual brightness adjustment; the privileged helper does not control brightness.

The helper does not depend on a live UI countdown. Its maximum renewable lease
is 60 seconds, the intended app heartbeat is 15 seconds, and an independent
watchdog schedules a check every 10 seconds. Serialized command work and OS
scheduling can delay execution; this is not a hard real-time sampling promise.
A disconnected client, expired deadline,
unknown safety observation, serious/critical thermal state, failed read, or
unexpected flag drift causes the helper to attempt restoration. The fixed
`pmset` child has a five-second execution limit and a bounded 0.25-second kill/reap window. If death cannot be confirmed, its inherited lock fences later recovery until the child exits. The live helper reopens the same validated lock inode on retry; it never explicitly unlocks an unverified child.

These values are bounded engineering targets, not a promise of exact physical
restoration timing. The helper retains recovery pending when restoration is
uncertain or fails, and retries from the watchdog path.

## Helper restart and journal recovery

Before accepting a new lease, the helper loads its fixed recovery record. The
record contains version, session UUID, generation, boot identity, and mutation phase; it never
contains a client path or command. The production journal is under
`/Library/Application Support/LidPilot`, with trusted root-owned ancestry,
restrictive permissions, no-follow opens, a 4 KiB bound, and atomic write/
`fsync`/rename behavior.

A verified-enable or explicitly authorized-restore record allows automatic restoration and independent read-back before clearing the record. A prepared/in-flight record is ambiguous if the flag is on or unknown, and requires explicit recovery; intent alone does not authorize clearing another controller. If the flag is off after acquiring the cross-process command fence, the incomplete record can be safely cleared. If the record is malformed, unsafe,
or cannot be restored, the helper reports recovery pending and blocks ordinary
acquisition. A corrupt journal is not permission to assume the flag is Off.

## Ambiguous ownership and external controllers

`SleepDisabled` is global and has no per-app ownership token. LidPilot refuses a
pre-existing active flag it cannot attribute to itself. It also stops or enters
recovery when an external writer changes the flag during a lease. It does not
silently write `0`, repeatedly fight the other utility, or claim that a read of
`1` proves panel power state.

The development host initially had `SleepDisabled=1` from another controller.
For the separately authorized September 21 hardware run, that controller was
quit through its normal path and the flag was independently observed off before
LidPilot acquired ownership. No unowned override was cleared. Developers should
use mock drivers for ordinary tests and never “clean up” a pre-existing flag by hand.

## Explicit recovery action

When the app reports Recovery required:

1. Keep the lid open, save work, and stop any other closed-lid/sleep utility.
2. Confirm that no LidPilot session or update is active. Do not remove the app
   or helper bundle while ownership is unresolved.
3. Open Settings → Helper & Recovery and review the observed flag, helper
   status, message, and diagnostic preview.
4. Choose **Restore Normal Sleep Policy…** only after acknowledging that this
   action can change the system-wide sleep override. The app sends the explicit
   `recover` operation, then verifies the flag is Off and recovery pending is
   false.
5. If verification fails, leave the state visible and preserve Recovery
   required. Reconnect the signed helper or obtain maintainer assistance rather
   than issuing an arbitrary root command.

The explicit recover operation is not an automatic startup shortcut. It is
available only after the app has no active session and the user has confirmed
the ambiguous state. It does not restore another utility's setting or promise
that unrelated assertions have gone away.

## Stop & Sleep and updates

In V2, Turn Off releases manual and workload requests and disarms agent hooks.
A running command is not killed when its protection ends. Inspect its terminal
and the app status; re-arm hooks or explicitly start a new request only after
resolving the cause. Stale agent events produce unknown state, never a success
notification. Restarted apps begin Off and do not reload task holds.

Stop & Sleep first completes the normal release/read-back path. It requests
macOS sleep only after assertions are Off and helper ownership is not pending.
If either check fails, it does not repeatedly request sleep and leaves the app
in Recovery required.

Both update methods wait for Off, verify helper cleanup and require an
open lid. Sparkle keeps new sessions blocked if a staged installation
was interrupted. Choose **Check for Updates…** to finish it.

If you used **Copy Command & Quit** for Homebrew, reopen the app even if
the command failed or you decided to skip the upgrade. It starts Off and
tries to restore a previously enabled helper. If macOS requests approval
or the helper needs attention, open **Settings → Helper & Recovery**.
Check the helper status before using closed-lid modes. See
[Homebrew](HOMEBREW.md) and [release gates](RELEASING.md).

## Uninstall and maintainer help

Use [`UNINSTALL.md`](UNINSTALL.md) only after cleanup is confirmed. Deleting the
bundle first can leave an unresolved global override. If the app cannot launch,
keep the Mac open and preserve the helper/journal state for a maintainer; do
not add a passwordless `sudo` rule or use an arbitrary root command.

Recovery tests cover delayed activation, generation invalidation, failed
restoration, helper restart, corrupt journal, replay/ownership rejection, and
update barriers. Real signed XPC, launchd, crash, and physical power recovery
remain G3-G5 validation work described in
[`HARDWARE_VALIDATION.md`](HARDWARE_VALIDATION.md).
