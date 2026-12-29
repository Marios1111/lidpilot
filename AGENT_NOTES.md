# LidPilot continuity

## 2026-12-29 — 2.0.6 build 27 published and verified

[Source `3494a41`](https://github.com/Marios1111/lidpilot/releases/tag/v2.0.6)
passed [CI](https://github.com/Marios1111/lidpilot/actions/runs/52600434623),
both Apple notarizations, Gatekeeper, signed feed and draft and public
download checks. The private ledger is at 27. Preserve these signed bytes
and use a higher build for any replacement. Physical retesting was waived
only for this release. Leave the installed app and working sessions alone.
See [verification](docs/VERIFICATION.md) and [upgrade steps](docs/HOMEBREW.md).

`1351025` makes Sparkle the default everywhere and retains explicit choices.
`87957b8` verifies an enabled helper before replacement and the restored
build on return. `be460ee` prepares Homebrew updates from Settings, copies
the command on the final quit decision and never runs brew. On relaunch,
including after a no-op, the app verifies the helper before allowing new
sessions. A late Sparkle completion cannot undo a committed install.

The AppKit quit and relaunch tests used simulated services. On both the
staged and live feeds, isolated hosts using the frameworks from 24 and 26
found 27, while 27 reported itself current. A separate Homebrew prefix
passed both direct upgrades, a fresh install and three removals. Wait for
a cold Homebrew index to finish before starting a time-limited dry run.

[Pages](https://github.com/Marios1111/lidpilot/actions/runs/52609743280)
deployed `54f1baa` after dev and main CI. All 23 public site responses
matched. The [tap](https://github.com/Marios1111/homebrew-tap/commit/e93c22cdaf4c5358eae1eb68bcdebf5d16e702d1)
at `e93c22c` serves the tested cask. Delivery is complete. Any new
correction requires a higher build. A feed change will not downgrade
installed clients. The working installation was untouched. Installed
helper replacement, a full in-app installation and the physical tests
remain unverified. When upgrading LidPilot 2.0.5 or earlier through
Homebrew, prepare manually once. The button is available from 2.0.6.

## 2026-12-29 — 2.0.5 build 26 published and verified

The [release](https://github.com/Marios1111/lidpilot/releases/tag/v2.0.5)
uses `c9f00b0`. [CI](https://github.com/Marios1111/lidpilot/actions/runs/52549836614),
both notarizations, Gatekeeper, signed feed and exact draft and public
downloads passed. The private ledger is at 26. Preserve all signed
assets and use a higher build for any replacement. The RC remains private.
The [verification record](docs/VERIFICATION.md) separates earlier Mac
evidence from new isolated tests. No physical 2.0.5 pass is claimed.

Both Homebrew installation paths and removals passed in a disposable
prefix. Uninstall revokes cask trust. Check the directory and receipt
before trying to load a removed cask. Use the full cask name for a new
install. Do not touch the live app or its settings. The owner will update
personally after finishing work and completing the documented cleanup.
The [stable deployment](https://github.com/Marios1111/lidpilot/actions/runs/52590120028)
used `d50ce38` on main after both macOS checks passed. The live page,
signed feed, film and legacy RC files matched. The [tap](https://github.com/Marios1111/homebrew-tap/commit/6573fa382af0af1db906d605f881634d7d7bad49)
at `6573fa3` serves the tested cask. Promotion is complete. Preserve
the release tag and signed files. The private release folder contains
the rollout record and receipts. Keep the unrelated ignore-file edit separate.

## 2026-12-29 — 2.0.5 stable scope approved using earlier evidence

The owner instructed release after the remaining checks using prior Mac
evidence. The [scope and limitations](docs/VERIFICATION.md) supersede the
earlier hold for build 26 only. Keep the installed app, helper, hooks,
preferences and power settings untouched. No new G1–G6, installed
performance or accessibility pass is claimed. The owner will upgrade via
Homebrew after publication. Do not start a physical test without consent.

Product code matches RC1 `7c3e4a8`. Build 26 uses the stable feed and
requires fresh signatures and tickets. Keep the private RC, its ledger and the
previous public distribution. The approved stable link guard at `8fdd797`
passed both locales and 2.0.4 public verification. The enlarged text fix
at `f06d665` passed 80 layouts and 42 keyboard selections. The owner
authorized a dev validation push and fixing CI. Confirm the final commit,
CI, packages, GitHub bytes, stable Pages from main, and tap in that order.
Keep the pre-existing ignore-file edit separate.

## 2026-12-29 — Private RC1 notarized, hardware acceptance deferred

Local `dev` started at `8b6effb`. Signed product revision
`7c3e4a8dcf5236adfdcd5fdbc3cf0c2d5b6623b2` is fixed at 2.0.5 RC1
build 25. Docs at `b008037` and website captures at `22e7f95` leave
the binary unchanged. Keep the pre-existing three-line `.gitignore`
edit separate. No push, merge, tag, publication or change to the installed
app, hooks, user settings or power policy. Stable 2.0.4 build 24 and the
tap at `04e46f9` were rechecked on December 29.

- [Audit, outcomes and rollout](docs/validation/2026-12-26-audit.md) ·
  [checklist](docs/validation/2026-12-26-coverage.md) ·
  [measurements](docs/validation/2026-12-26-performance.md) ·
  [RC checks](docs/validation/evidence/2026-12-29-rc1-checks.json).
  All 277 paths matched at the signed revision. On resumption check only
  the new diff against that revision and retain the review of later files.
- Session safety and event decisions are in [Architecture](docs/ARCHITECTURE.md).
  The parent-acquisition regression failed three assertions and passed
  eight focused tests after `a8878a5`. The integrated app, package and
  mock suites passed. Six batches of eight parallel children all started,
  worked and ended. The screen deadline survived. Repeated routine
  successes retain two rows for 25 pairs. No helper renewals were skipped.
  A mandatory block disarms automation while an independently safe screen
  timer can continue. Fresh verified Off is required for Repair and Remove.
- The owner retained current power-source behavior. The contradictory
  reading occurred in a restricted process only. Earlier observed 20%
  safety pauses belong to build 24. Keep original protections and user
  preferences. Use unrestricted read-only power observations for actual
  host state, without querying the installed control socket.
- The private export and disk image passed signing, Apple notarization,
  staple validation and Gatekeeper. The standalone ZIP signature checks
  against both app versions. All five artifacts, feed and notes signatures,
  isolated RC Pages and cask refusal passed. Final private set and evidence
  are in ignored `release-private/2.0.5-rc.1-25/`. Check `SHA256SUMS`.
  The local ledger now rejects build 25. Its build-21 predecessor is
  preserved under `evidence/`. Do not repeat signing or Apple submissions.
- Local Sparkle 2.11.1 refuses package installers. Verify new feed IDs.
  Defer strict client enforcement until an identified signed feed ships
  and compatibility is demonstrated. Preserve the stable feed and prior
  signatures. Current screenshots, typography and responsive interactions
  passed offline review. Simulated clipboard Success is the preview default.
  The live implementation still requires a successful clipboard response.
- The [27-second film](media/one-last-build/DIRECTOR.md) uses the approved
  picture and the one approved Will take. No more speech generation is
  needed. The 4K and 1080p picture rebuilt byte for byte. All three
  narrated exports passed frame, audio and caption checks. Deliverables
  holds the private take in `narration/`, editable scene and 95 plates in
  `film-production/`, and 30 verified deliverables in `final-film/`.
  Keep the web encode, poster, transcript and WebVTT together.
- The redesigned site uses the film from `d9d3aea`. All 81 browser checks,
  19 sampled transition frames and 30 continuous caption samples passed
  in Chrome. WebKit exposed a caption covering the heading at 320 px.
  Corrected CSS passed all 36 WebKit caption samples across six views.
  Playback is user-started. Browser controls can cover the lower helper
  note. The page and transcript repeat it, and both players describe it.
  Local Pages validation verified all five public 2.0.4 artifacts.
  The release links and signed feeds still refer to published builds.
- [Checks after signing](docs/validation/2026-12-29-film-and-web.md)
  cover the integrated site at `f9cfa52` and the Homebrew test at
  `bf2991f`. All 309 tracked paths are accounted for, including 179
  first-party files and 27,207 lines. Apple Ruby and portable Ruby passed
  in C and UTF-8 locales. Signed CLI help and native Sparkle comparator
  checks used isolated copies. No app, updater or helper was launched
  by those checks. Check both DMG links, release notes, README and version
  separately from the five signed assets before publishing.
- The owner's latest instruction is to leave the installed Mac untouched
  until their work is finished and they say so. Wait for explicit approval
  before replacement, helper or power changes and each physical procedure.
  Release requires [hardware acceptance](docs/HARDWARE_VALIDATION.md), the
  supported upgrade and uninstall path and a new stable build 26.
  The owner requested release after qualification and will upgrade their
  own installation via Homebrew. Keep private RC and stable work separate.
- The active checkout moved under `coding mac/side projects/LidPilot/LidPilot`.
  Evidence is under `../Deliverables/LidPilot-Engineering-Audit-20261229`
  and temporary `/private/tmp/lidpilot-audit-20261229`. The December 26
  scratch directory is gone after reboot. Use the retained summaries and
  current evidence. The five owner-approved obsolete build caches from
  December 29 were removed after verification. Retain the current builds,
  unpublished packages, source captures, private footage and evidence.

## 2026-12-24 — 2.0.4 publication and README

- Published v2.0.4 at 9f42608, Pages from d2a624b and tap 04e46f9.
  CI and public asset checks passed. RC1 was removed with preferences
  retained. The owner installed Homebrew 2.0.4 build 24.
- The GitHub README uses the native product-follow-lid preview from the
  same panel source as v2.0.4. The website now uses matching native
  captures for all three modes and Off. Preserve natural aspect ratios.
  Checked mode switching at 320–1440 px with and without reduced motion.
  The film and signed feeds are separate. See release-private/2.0.4-24/ROLLOUT.md.

## 2026-12-24 — 2.0.4 preparation

- Installed 22 matches the archived 2643f7b build. Codex 0.154.0 uses an
  owned in-home hooks link here. Settings confirms the target before an edit.
  Keep CLI writes fail-closed and all hook changes blocked during sessions.
- RC1 build 23 uses the RC feed. Keep the stable build 21 distribution and
  private build 22 rollback intact. RC1 d59e62d subsequently installed with
  approval. Signed helper, isolated synthetic Codex and attended battery
  Follow Lid checks passed. Marios approved local stable build 24 preparation
  for that scope. No publication yet. After actual release, remove the
  registered RC safely for Marios to install via Homebrew himself. Existing
  cask receipt is 2.0.3. Preserve preferences and the signed rollback ZIPs.
  Stable 24 source 9f42608 signed and notarized after explicit approval.
  Private files, cask and handoff in release-private/2.0.4-24/. Publication
  metadata follows the source locally. RC1 was active again after testing.
  See [verification](docs/VERIFICATION.md) for gates.

## 2026-12-12 — Memory and lifetime follow-up

- The [hosted check for `859c0a2`](https://github.com/Marios1111/lidpilot/actions/runs/48901476756)
  passed. Use it as the comparison point for the resource follow-up. The
  original session/UI review started from `e9af9b0`.
- `466cef5` closes the listener on scope exit and the probe on a rejected
  endpoint. Only the dispatch source cancellation handler closes its own
  descriptor. XPC completion cancels the 30-second fallback while preserving
  a live timeout if both callbacks disappear.
- `9a929bd` keeps hook replay history in SessionController for one armed
  period. Keep it through idle gaps, discard it on Stop, safety shutdown or
  disarm. The registry validates before mutation, so a second full snapshot
  is unnecessary. Keep the identity check on decode and the 128/512 bounds.
- Window lifetime checks use the ad-hoc Debug fixture, disposable mock
  sessions and `leaks --noContent`. Never run preview commands against the
  installed session. A short app-only reading cannot satisfy the signed
  app/helper gate in [PERFORMANCE.md](docs/PERFORMANCE.md).
- `32db145` releases closed windows and sheet data. A four-second delay
  keeps quick popover reopens warm. An immediate teardown trial made those
  reopens slower and disabling animation did not eliminate transient memory
  spikes. Start before onboarding routes directly to Welcome even when the
  panel has never opened.
- Hosted Xcode 26.3 rejected the Debug probe's weak-capture closure in
  `c147093` after local Xcode 27 passed. Use a main-actor weak NSHashTable
  to track both controllers. The native smoke verified both deallocate.
- The [resource checks](docs/VERIFICATION.md) cover 209 regular tests, a
  separate 156-test profiling build, CLI and UI smoke, callback and socket
  lifetimes, plus 36 simulated cycles. The final window fixture settled
  at 57.70 MiB versus 68.72 MiB at `859c0a2`. The two auxiliary windows
  cost more CPU to recreate. Results are local and exclude signed helper
  and real hardware qualification. No installation or release.

## 2026-12-12 — Session, helper and native interface review

- Baseline `dev` at `e9af9b0`: ad-hoc Debug/Release, 122 Runtime,
  34 Core, 16 hostless app tests, profiling fixtures and static checks passed.
  Xcode paused on Keychain lookup for the public Sparkle binary. Resolving once
  with `xcodebuild -resolvePackageDependencies -packageAuthorizationProvider netrc`
  and the same temporary SourcePackages path unblocked the normal scripts.
- Keep the installed build 21 and its live session untouched. Read-only baseline
  showed AC, lid closed, SleepDisabled 1 and both LidPilot assertions. No release,
  installation, helper registration or real power changes authorized. Preserve
  the unrelated local .gitignore change.
- Two new hostless fixtures reproduced duplicate helper unregistration and
  a spurious Off event when a Start won update admission. Only a prepared
  check may unwind its helper state. A same-build interrupted check can retry.
- Reviewed source `f8bc8d2` on `dev` keeps independent system, display and
  helper deadlines. Unchanged task events reschedule the earliest heartbeat
  without publishing another session transition. Preserve the final safety
  sample and require explicit Off on both helper and app cleanup paths,
  including replies from earlier helper builds. The idle watchdog skips the
  mutation fence only after a healthy bootstrap with no unresolved state.
- The native panel separates preference, manual request and effective mode.
  `scripts/smoke-ui.sh` now requires 46 fresh renders and a simulated sleep
  while monitoring is armed. Use `LIDPILOT_UI_TESTING=1` on the isolated
  Debug executable. The UI driver can reopen a closed bundle without this
  environment. One extra idle Debug process was identified and stopped by
  exact path and PID after verifying it held no assertions.
- [Verification and attended follow-up](docs/VERIFICATION.md) record the
  203 passing local tests, separate instrumentation checks, 65-second CLI
  smoke and limits of the timing observations. No installed candidate, live
  helper transition, physical display, spoken VoiceOver or release acceptance.
  The local LidPilot review gallery is outside the worktree. No captures,
  raw diagnostics or profiling logs belong in a release.
- The first push through `477b77a` passed package tests but hosted Xcode
  26.3 (Swift 6.2.4) crashed during IR generation for the direct Boolean
  setter in `PilotPanel.swift`. The same source built with local Xcode 27.
  Keep the explicit setter closure used by both lock toggles. No runner,
  toolchain, isolation or test-coverage changes are needed.
- A final contrast pass after `1d5cc86` uses the adaptive primary color at
  82% opacity for small supporting instructions. Selected-mode and Welcome
  samples now measure about 6:1 in light mode with no grid change. See
  the verification record for dark readings and measurement limits.

## 2026-11-12 — Actual notarized release installed; test junk removed

- User explicitly requested replacing the test candidate with the published
  notarized 2.0.3 and cleaning its junk. Homebrew upgrade succeeded; its receipt
  now records 2.0.3. Every installed bundle file/symlink (71 total) matches the
  checksum-verified published ZIP exactly. Gatekeeper reports Notarized
  Developer ID; deep/strict signing and stapled-ticket checks pass.
- User removed the helper, disabled Launch at login and quit before replacement;
  then restored helper approval and Launch at login. Final native CLI read-back:
  app/helper build21, healthy helper, Off, both assertions off, override 0,
  no lease/ownership/recovery. No additional closed-lid/power test was run.
- Removed 60 inactive, owned LidPilot build/cache/temp/duplicate-app items,
  2,126,163,968 allocated bytes (~2.13 GB), after process/open-file checks.
  Includes local build20 duplicates, local build18/19 ZIPs, generated build
  products and temporary release/test workspaces. Source, production preferences,
  signing/Keychain stores, runtime sockets, current Homebrew DMG cache and the
  existing official 2.0.2 rollback ZIP are preserved. A Finder .DS_Store race
  required one targeted cleanup correction; all 60 original targets are gone.
- Compact native screenshots/samples, the read-only probe source, installed
  status and cleanup receipts remain in
  `release-private/validation/2026-11-12/` (~504 KB). Refer to the current
  installation entry in `docs/VERIFICATION.md` for exact installed hashes.
  The earlier publication checkpoint's candidate/backup paths below are historical.

## 2026-11-12 — Follow Lid brightness shipped

- User authorized built-in brightness zero while Follow Lid is closed,
  restoration on reopen preserving original/automatic settings, commit/push,
  release and deployment. After public control failed, the user approved a
  narrow private DisplayServices brightness Get/Set exception “if no other
  option”. Public ColorSync supplies UUID identity. No other private controls,
  privileged-helper expansion, external-display blanking or Low Power Mode
  changes were authorized. Low Power Mode remains user-controlled.
- Source/tag: `6894d351d0b07bdbefef64932c225b550b1fcee4` / `v2.0.3`, build 21.
  Stable metadata commit `734022d` followed; final documentation follows that.
  Both `dev` and `main` are updated normally, without force/history rewriting.
- GitHub release 2.0.3, Homebrew tap commit `cea48b0`, website and signed stable
  feed are published. Pages run `43292674416` passed. Canonical public homepage
  advertises 2.0.3; fetched feed/notes/manifest and legacy RC4 feed match tracked
  bytes exactly. App/DMG notarization, staples, Sparkle signatures and all five
  downloaded release files verified. Exact evidence: `docs/VERIFICATION.md`.
- 122 Runtime + 34 Core + 16 app tests, static checks, Debug/signed Release
  builds, native mock rendering/cleanup and source CI `43291110566` pass.
  Publication/docs commits do not change runtime; their automatic CI runs were
  still running at the publication checkpoint, so they are not claimed green.
- User twice confirmed correct brightness on reopening. The second independent
  recorder captured two closed samples at zero then exact restoration to
  0.6548957228660583, with the session still active. Both bounded tests expired
  Off/override off. Full scope/limits:
  `docs/validation/2026-11-12-follow-lid-brightness.md`.
- At the initial publication checkpoint, installed app/helper were 2.0.3/build
  21, signed local native-test candidate,
  Approved helper, final Off/both assertions off/flag 0/no ownership or recovery.
  Its build/signing bytes differ from the notarized public archive, despite
  identical source/build number. Do not claim the exact public artifact is
  installed at that checkpoint. Build 20 backups were retained under
  `release-private/local-validation/2026-11-12/`; the task-created old app copy
  was moved out of `/Applications` into that rollback folder. Original session
  deadline was saved before replacement and never extended or restarted.
- Brightness restoration is persisted before dimming, targets the same built-in
  UUID, respects newer nonzero changes and runs before renewal on reopen.
  Failure still releases power controls and remains Recovery. Native crash/
  relaunch, other OS/Mac/display combinations and long duration remain untested;
  zero brightness does not prove physical panel power-off.
- Operational findings: tool sandbox hid online displays although the lid was
  open; unsandboxed native reads worked. Durable preferences tests/Xcode caches
  also need approved filesystem access. A detached recorder ended with its
  launcher; use an active exec session for recordings. CUA timed out twice, so
  the user performed helper removal/approval and Quit through native UI.
- Homebrew style requires the recognized tap; the temporary clone's path-only
  check was rejected. Actual clean tap at
  `/opt/homebrew/Library/Taps/marios1111/homebrew-tap` was updated and pushed;
  one cask/no offenses. The installed Homebrew receipt was not changed.
- User requested explicit RTK use. Its output filtering was already active;
  use supported `rtk git`, `rtk gh`, `rtk rg`, and `rtk read` wrappers where useful.
