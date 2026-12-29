# After RC1 · December 29, 2026

This is the checkpoint through `bf2991f`. See [verification](../VERIFICATION.md)
for the subsequent link guard, enlarged-text fix and stable release decision.

**The public release is still 2.0.4 build 24.** The private 2.0.5 RC1 was signed at `7c3e4a8`. Review through `bf2991f62b076907d2f7759936320d430e978c80` found no subsequent changes to the app, helper, CLI, project, version, dependency pins, signed feeds or release defaults. The redesign and film are local. Stable build 26 requires [hardware acceptance](../HARDWARE_VALIDATION.md), release qualification and a separate signature.

[Engineering audit and rollback](2026-12-26-audit.md) · [Signed revision inventory](2026-12-26-coverage.md) · [Benchmark methods](2026-12-26-performance.md) · [Distribution checks](2026-12-26-distribution.md) · [Private RC1 digests](evidence/2026-12-29-rc1-checks.json)

## Product and interface decisions

- **Native app.** The menu keeps macOS system typography and the three operating modes. Agent setup explains connection and arming separately. A blocked task explains the next action. Recovery remains available when the helper cannot report a fresh Off state. Copy feedback uses a simulated clipboard in the review fixture. A real copy needs a successful write.
- **Website.** The chosen mixed heading pairs a system sans with a serif accent. The artwork frames a real product panel. Visitors can compare the three modes, see how Agent Tasks works, watch the film, inspect the safeguards and choose the signed download or Homebrew. A shared panel keeps the controls in place when the mode changes. The download, instructions and film remain usable when scripts are unavailable.
- **Motion.** The coast settles after one introduction. A short change of panel and a check mark confirm actions. Copy can report success, delay or refusal. The offline preview defaults to simulated success. The shipping code waits for a successful clipboard response. Reduced motion and increased contrast suppress the coast sequence. A continuous loop would add work while the visitor reads.
- **Playback.** A full-poster Play target with a lower-left label keeps the hinge visible. Keyboard playback transfers focus to native controls. Native playback remains available with scripts disabled or if the first attempt fails. Visitors can enable captions or read the transcript. No video is fetched on initial page load in the tested served-page configuration.

## Rendered verification

| Surface | Observed result | Remaining limit |
| --- | --- | --- |
| Native app | 55 mock screens, 28 copy-feedback frames and 12 extra Settings views. Scrolling a 709 × 600 window reached the lower controls. | Live VoiceOver, keyboard registration, display settings and real provider sessions remain open. |
| Chrome | 81 checks at 16 responsive widths plus five preview layouts. The intentionally missing image recovered on retry. Reviewed 19 transition frames and 118 additional motion samples. | These are instrumented browser runs. The preview simulates clipboard outcomes. |
| Layout | In 24 delayed loads the corrected control area produced zero measured layout shift. Motion stopped after the opening and when offscreen. | In one desktop sample the first 2.35 seconds took 130.3 ms of renderer CPU with motion and 4.1 ms without. At 390 px the figures were 289.0 and 5.9 ms. These are startup costs, with no energy conclusion. |
| Film in Chrome | Three uninterrupted playbacks at 320, 390 and 1440 px reached the end and showed all 30 expected cue instances. Four seek runs checked 40 cue instances. | When visible, native controls can obscure the lower helper note. The page, accessible description and transcript repeat it. |
| Film in WebKit | A 320 px subtitle covered part of the title. A smaller narrow-screen cue rule cleared it. All 30 moving and six paused readings matched across 320, 390 and 1280 px in both appearances. Also checked two views without page scripts. | Clearance remains tight at 320 px. WebKit snapshots do not establish device Safari transport behavior or assistive speech. |

The browser evidence matches all 14 reviewed page inputs in `f9cfa52`. The [site guide](../../website/README.md) records the source layout. The [film guide](../../media/one-last-build/DIRECTOR.md) records the edit and rebuild procedure.

## One last build

The six shots use the staged native app, the original coast and a Blender notebook. The manual timer and linked Codex task are separate examples. The edit preserved the approved timing. One gull moved left to clear the heading. Frame 501 supplies the poster. The hinge closes across 94 moving plates over a fixed base. Inspection found no reversal. The contact is at frame 556, 22.24 seconds and sample 1,067,520. Frame and sample indices start at zero.

The original 4K and 1080p silent pictures rebuilt byte for byte. The edit splits one approved Will take at seven pauses without speeding it up. Twelve locally made effects and a stereo surf bed accompany it. Each finished export has 675 frames at 25 fps, 27 seconds and 1,296,000 decoded stereo sample pairs at 48 kHz. Ten caption cues accompany the [web copy](../../website/assets/lidpilot-intro-web.mp4) and [descriptive transcript](../../website/assets/lidpilot-intro-transcript.txt).

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| 3840 × 2160 master | 25,369,727 | `bbea2dc5a73d66c7455279a1fb88dd57cefa352b7648bf62583159e22fd31a66` |
| 1920 × 1080 master | 9,358,331 | `8c3a2e3317f21f1d28729d6403b6643b8ec6be4298b72ec28637a7a6d1d1a54c` |
| 1280 × 720 website | 1,625,439 | `bb26c5ff77a419d6903149a95bfe1534245b2cf6b476742f6a9e536acfeacf37` |

The previous web movie was 1,811,978 bytes and 41 seconds long. The new one is 10.29% smaller in total bytes and shorter. This comparison does not imply a lower bitrate. The poster grew from 33,034 to 42,215 bytes. Both masters measured −16.55 LUFS and −2.38 dBTP. The web copy measured −16.57 LUFS and −2.35 dBTP.

## Signed CLI sample

Both signed CLI copies matched their archived bytes. Only `--help` ran, in disposable homes without connecting to the installed app. Output matched byte for byte. Two 24–25–25–24 blocks ran nine invocations per batch, discarding the first of each batch. The table shows medians and nearest-rank p95 for 32 retained runs per build. Wall time spans Darwin `posix_spawn` through `wait4`. CPU time includes child user and system time. RSS is each child's peak resident set.

| Measurement | 24 median | 25 median | 24 p95 | 25 p95 |
| --- | ---: | ---: | ---: | ---: |
| Wall time in ms | 11.108 | 9.962 | 14.654 | 12.615 |
| Process CPU in ms | 8.283 | 6.861 | 10.997 | 9.133 |
| Peak RSS in MiB | 4.891 | 4.344 | 4.938 | 4.391 |

Batch wall medians overlapped. The CLI executable grew from 821,552 to 873,120 bytes. These short warm runs cannot establish app launch speed, event delivery cost, steady memory or battery life. The [signed ten-minute measurement](../HARDWARE_VALIDATION.md#performance-and-accessibility-acceptance) remains open.

## Release evidence

- The [Homebrew fixture](2026-12-26-distribution.md) reproduced a Unicode failure on two Ruby versions. The corrected test passed on 2.6.10 and 4.0.10 with both C and UTF-8 locales. Offline metadata, project and feed checks also ran on the installed portable Ruby 4.0.10 with REXML 3.4.4 and xcodeproj 1.27.0, using temporary links to existing libraries. This confirms those combinations in the fixture. The release host still needs its own runtime recorded.
- The Sparkle 2.10.0 and 2.11.1 public version comparators both ordered build 24 before 25 and returned equality on self-comparison. Signed feed and ZIP checks are recorded separately. No updater ran. Discovery, refusal during active work, replacement, cancellation and removal require the real lifecycle checks.
- The stable Pages check verified all five public artifacts. A separate local comparison checked 27 anchors, two download links, release notes, README, install command and the visible version against 2.0.4. The unmodified Pages validator accepted three deliberately stale page links in disposable copies. An independent link check rejected each stale link, a missing download and missing notes, and accepted valid multiline attributes. The published files were unchanged.
- An offline version-only rehearsal found that the private ledger refuses reuse of build 25. Build 26 clears the numeric floor. The hardware status remains pending. Recheck all floors, the accepted changes and the actual new packages before [publication](../RELEASING.md#publication-order-explicit-operator-action).

## Coverage after signing

The [earlier checklist](2026-12-26-coverage.md) accounts for all 277 paths at the signed revision, including 157 first-party files and 25,006 lines. At `bf2991f`, the inventory has **309 tracked files, 179 first-party files and 27,207 first-party lines**. Compared with the signed revision, 32 paths were added and 23 revised. No paths were removed. All 31 changed first-party text files were reviewed. Twelve media assets were checked by identity and rendered or decoded contents. Twelve records were checked for their changes and evidence. The report you are reading and its navigation edits come after the measured revision.

Ranges below are inclusive. Blobs are ten-character Git prefixes. The full inventory also includes 68 references, 39 media assets, 20 historical data sets, two generated Xcode files and one generated lockfile. The separate pre-existing ignore-file edit is outside the committed comparison. No mark below substitutes for a physical test.

| Reviewed range or size | Path | Git blob | Scope |
| ---: | --- | --- | --- |
| ☑ 1–10 | `media/one-last-build/.gitignore` | `200146d9c5` | Full text · new |
| ☑ 1–30 | `media/one-last-build/SOURCE.txt` | `6af6ef6eb5` | Full text · new |
| ☑ 1–8 | `media/one-last-build/assets/SHA256SUMS.txt` | `7a80c8febb` | Full text · new |
| ☑ 1–2 | `media/one-last-build/assets/coast.js` | `f319ff1ca4` | Full text · new |
| ☑ 1–120 | `media/one-last-build/assets/coast.svg` | `40f56204a5` | Full text · new |
| ☑ 1–104 | `media/one-last-build/blender/film_gate.py` | `d9975ebdc8` | Full text · new |
| ☑ 1–78 | `media/one-last-build/blender/inspect_plates.py` | `7aa381204c` | Full text · new |
| ☑ 1–574 | `media/one-last-build/blender/notebook.py` | `09c199863e` | Full text · new |
| ☑ 1–4 | `media/one-last-build/blender/run.sh` | `94872fccff` | Full text · new |
| ☑ 1–108 | `media/one-last-build/coast.js` | `c0e286d30a` | Full text · new |
| ☑ 1–115 | `media/one-last-build/film.js` | `d468584569` | Full text · new |
| ☑ 1–22 | `media/one-last-build/index.html` | `923054c65d` | Full text · new |
| ☑ 1–178 | `media/one-last-build/product.js` | `7c6dc2a1ab` | Full text · new |
| ☑ 1–103 | `media/one-last-build/timeline.js` | `24c00f3cfb` | Full text · new |
| ☑ 1–99 | `media/one-last-build/tools/deliver.py` | `afb2807555` | Full text · new |
| ☑ 1–37 | `media/one-last-build/tools/derive.cjs` | `b39e8d874c` | Full text · new |
| ☑ 1–19 | `media/one-last-build/tools/host.cjs` | `19a18b53ff` | Full text · new |
| ☑ 1–38 | `media/one-last-build/tools/import-coast.py` | `97e718beff` | Full text · new |
| ☑ 1–26 | `media/one-last-build/tools/output.cjs` | `d29848bae8` | Full text · new |
| ☑ 1–129 | `media/one-last-build/tools/render.cjs` | `8298691f01` | Full text · new |
| ☑ 1–231 | `media/one-last-build/tools/sound.py` | `f64161187f` | Full text · new |
| ☑ 1–97 | `media/one-last-build/tools/verify.py` | `5524e4f779` | Full text · new |
| ☑ 1–149 | `scripts/test_homebrew_cask.rb` | `6532661d81` | Full text · updated |
| ☑ 1–99 | `scripts/verify.sh` | `cbc671f3ae` | Full text · updated |
| ☑ 1–44 | `website/README.md` | `4f87d70797` | Full text · updated |
| ☑ 1–145 | `website/assets/coast.svg` | `57e070e802` | Full text · updated |
| ☑ 1–34 | `website/assets/lidpilot-intro-transcript.txt` | `46cd2757cd` | Full text · updated |
| ☑ 1–31 | `website/assets/lidpilot-intro.vtt` | `579f4a5967` | Full text · updated |
| ☑ 1–232 | `website/index.html` | `363a4c69ad` | Full text · updated |
| ☑ 1–132 | `website/site.js` | `d914580c8e` | Full text · updated |
| ☑ 1–578 | `website/styles.css` | `60667987dd` | Full text · updated |
| ☑ 792,293 bytes | `media/one-last-build/assets/icon-light.png` | `1241d4d9bd` | Media · new |
| ☑ 440,004 bytes | `media/one-last-build/assets/product-agent-connected-off.png` | `ad3c7600be` | Media · new |
| ☑ 481,883 bytes | `media/one-last-build/assets/product-agent-ready.png` | `ca721e2743` | Media · new |
| ☑ 542,712 bytes | `media/one-last-build/assets/product-agent-working-dark.png` | `57e821d2f1` | Media · new |
| ☑ 531,074 bytes | `media/one-last-build/assets/product-agent-working.png` | `59888b0732` | Media · new |
| ☑ 442,782 bytes | `media/one-last-build/assets/product-keep-mac-running.png` | `cbe72d79c1` | Media · new |
| ☑ 42,215 bytes | `website/assets/film-poster.jpg` | `9174ebb403` | Media · updated |
| ☑ 131,650 bytes | `website/assets/follow-lid.png` | `8ed4d8fff6` | Media · updated |
| ☑ 133,851 bytes | `website/assets/keep-mac-running.png` | `58d67a572e` | Media · updated |
| ☑ 136,034 bytes | `website/assets/keep-screen-on.png` | `36616ae84b` | Media · updated |
| ☑ 1,625,439 bytes | `website/assets/lidpilot-intro-web.mp4` | `5edfc397bc` | Media · updated |
| ☑ 132,300 bytes | `website/assets/panel-off.png` | `2ba45a2b60` | Media · updated |
| ☑ 1–251 | `AGENT_NOTES.md` | `32646a412a` | Record · updated |
| ☑ 1–320 | `docs/ARCHITECTURE.md` | `d7ed422917` | Record · updated |
| ☑ 1–226 | `docs/DEVELOPER_TOOLS.md` | `cb2b474a44` | Record · updated |
| ☑ 1–179 | `docs/SAFETY.md` | `6e56384066` | Record · updated |
| ☑ 1–1,058 | `docs/VERIFICATION.md` | `536bb40bc1` | Record · updated |
| ☑ 1–141 | `docs/validation/2026-12-26-audit.md` | `47bc7b89bf` | Record · new |
| ☑ 1–375 | `docs/validation/2026-12-26-coverage.md` | `330d706d51` | Record · updated |
| ☑ 1–71 | `docs/validation/2026-12-26-distribution.md` | `297c429f22` | Record · updated |
| ☑ 1–220 | `docs/validation/evidence/2026-12-29-rc1-checks.json` | `44c7e9c843` | Record · new |
| ☑ 1–13 | `media/README.md` | `c34b0e7444` | Record · updated |
| ☑ 1–76 | `media/one-last-build/DIRECTOR.md` | `205feec00a` | Record · new |
| ☑ 1–38 | `media/one-last-build/blender/README.md` | `a155ceb9d8` | Record · new |
