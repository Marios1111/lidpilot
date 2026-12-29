# Distribution evidence · December 26, 2026

**The public 2.0.4 artifacts verified. The revised local source is still unqualified for release.** These are point-in-time checks from one Apple Silicon Mac running macOS 27.3 (26C60). Neither GitHub release reported immutable assets. Use the digests below to identify the downloads assessed here.

## What shipped

| Public release | Build | Tag commit | Distribution |
| --- | ---: | --- | --- |
| [2.0.3](https://github.com/Marios1111/lidpilot/releases/tag/v2.0.3) | 21 | [6894d35](https://github.com/Marios1111/lidpilot/commit/6894d351d0b07bdbefef64932c225b550b1fcee4) | Historical stable, distinct from private build 22 |
| [2.0.4](https://github.com/Marios1111/lidpilot/releases/tag/v2.0.4) | 24 | [9f42608](https://github.com/Marios1111/lidpilot/commit/9f4260849150e2382712327d49144ae96294122f) | Latest stable on the observation date, distinct from RC1 build 23 |

All ten release downloads matched the sizes and SHA-256 digests returned by GitHub. Each manifest matched all four listed assets. Feed, notes and full ZIP update signatures verified for each cut. The [live feed](https://lidpilot.app/updates/appcast.xml), [notes](https://lidpilot.app/updates/LidPilot-2.0.4.md) and [manifest](https://lidpilot.app/updates/manifest.json) matched the 2.0.4 assets. The preserved legacy RC4 signatures passed separately. All 23 tracked files served from [lidpilot.app](https://lidpilot.app/) and its landing route matched the [starting revision](https://github.com/Marios1111/lidpilot/tree/8b6effb5bdab923124be784f32f261014ad46260). The redesign is local.

### Signed packages

- Both DMGs passed image verification, strict code signing, stapled ticket validation and Gatekeeper. Both apps on read-only disk images and both apps extracted from ZIPs passed deep strict verification, staple validation and Gatekeeper as notarized Developer ID applications. Both temporary images were detached.
- Within each version, 65 files matched in content and mode and six symlink targets matched between the two distribution formats. App, helper and CLI were arm64 only, with macOS 15 minimum deployment, hardened runtime, secure timestamps and one Developer ID team. The app and helper identifiers, daemon label, Mach service and embedded program agreed. The standalone CLI had a signing identifier and no version plist.
- Both releases bundled Sparkle 2.10.0 build 2064 with signed feeds, verification before extraction, daily checks and manual installation. Their helper attributed protocol 1 in its embedded plist while running protocol 2. The local fix aligns the metadata without changing the protocol. No issued package was modified.

### Install, upgrade and rollback rehearsal

A temporary file replacement used the verified 2.0.3 DMG payload and 2.0.4 ZIP payload. It retained the old bundle for rollback. The fixture checked the full 71-entry inventory after each placement, then removed the staged app. Synthetic preferences, a recovery journal, a brightness marker and unrelated hooks were unchanged.

A second rehearsal used Homebrew itself, with a private prefix, home, cache, tap, cask-specific trust and Applications directory. The test disabled sudo, auto-update, analytics and automatic cleanup. The casks contain a single app artifact and no quit, activation or privileged cleanup actions. All commands operated on the disposable prefix.

1. Generated separate casks from each verified version's manifest and DMG. Homebrew fetched both DMGs and returned byte-identical copies. The 2.0.4 cask resolved the exact tag and filename, with SHA-256 checking enabled.
2. Installed 2.0.3 without launching it. Verified both explicit and environment app directories in the temporary receipt, the installed symlink target, all 71 entries, build 21 and deep strict signing.
3. Upgraded via `brew upgrade --cask --greedy --no-quit` to 2.0.4. Repeated the same checks with build 24 and verified the old cask entry was removed.
4. Uninstalled the disposable cask. The temporary receipt was absent and the test Applications directory was empty. Fingerprints of the live app, real receipt and real tap file matched at every checkpoint, including file identity, mode, modification time and content.

The first check stopped because the receipt records the destination under `explicit` and `env`. The corrected check requires both and the actual symlink to agree. macOS signing verification also failed inside the restricted process even with identical payloads. Both copies passed with access to the operating system's trust services. No user app was quit, replaced or launched during this rehearsal.

The [published tap](https://github.com/Marios1111/homebrew-tap/commit/04e46f97e636b32f330517173378561c77c51382) matched the original generated cask, SHA-256 `19f15c6306d3a21feae44ce8b72ae7935e995a933c925778e0442ebbffb658c6`. Homebrew classified its literal URL as unversioned and failed the audit. The revised generator interpolates the version twice and retains the verified digest. The new 2.0.4 cask passed Ruby syntax, Homebrew audit, style and dry-run install in isolation. The published tap still needs this change when publication is authorized. See [cleanup and tap guidance](../HOMEBREW.md).

### December 29 follow-up

The local cask test failed under `LC_ALL=C` on both Apple Ruby 2.6.10 and the already installed portable Ruby 4.0.10. The cask includes a Unicode menu path. The test read stdout as US-ASCII and passed the generated source to Ruby on stdin, which also used the locale. The revised test validates UTF-8, compares file and stdout bytes and parses the actual file. Both interpreters passed with `C` and `en_US.UTF-8`. The current release fixture generated identical cask bytes in both locales. The published tap and installed app were untouched.

The portable interpreter also passed the release metadata and Pages self-tests and project check on the RC1 source with REXML 3.4.4 and xcodeproj 1.27.0. A disposable load path supplied existing base64 and xcodeproj files, which the bare portable distribution lacked. This test did not change the release runtime or establish a standalone installation.

## Updater migration

The reviewed local dependency is [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1), revision `7653e0fd5fedeac1951de8059ca891396f8b808c`, binary archive SHA-256 `a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628`. The reviewed license matched the previous pin. The upstream advisories concern [delta processing](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-gp69-q8j4-86h7), [sandboxed launcher configurations](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-rw5q-p75w-q253) and [installer packages](https://github.com/sparkle-project/Sparkle/security/advisories/GHSA-gcjm-h3jh-p2vc). The observed LidPilot feed distributes a signed full ZIP. No conclusion about an active incident follows from the older dependency version.

The local app disallows package updates. New generated feeds must contain exactly one correctly namespaced identifier for `com.lidpilot.app`. The historical feeds are recognized by their exact digests. The published stable feed lacks this identifier. Leave strict client enforcement off until a matching signed feed is actually served and old and new clients have been tested against it. See [Sparkle migration guidance](https://sparkle-project.org/documentation/upgrading/) and [the key definitions](https://sparkle-project.org/documentation/customization/).

A disposable signing exercise used the resolved tools, an ad hoc local Release app, a temporary key pair and an isolated RC label. It generated a signed full ZIP, notes and feed, confirmed the new identifier and verified all three signatures against the temporary public key. The temporary private key was removed. Mismatched and missing identifiers, stale dependency pins and invalid release settings were covered by rejection tests. No publisher key or new notarization was used.

**Still open for the local revision** are first launch under quarantine, signed helper installation and replacement, real peer identity, interrupted-update recovery, Sparkle discovery and installation from the previous production app, attended hardware checks and removal of a launched, registered installation. A successful dry-run does not clear these gates. Use [the release procedure](../RELEASING.md) and [the hardware checklist](../HARDWARE_VALIDATION.md).

## Downloaded SHA-256 digests

### 2.0.3 build 21

| GitHub release asset | SHA-256 |
| --- | --- |
| [manifest.json](https://github.com/Marios1111/lidpilot/releases/download/v2.0.3/manifest.json) | `9e3ec33684dea49973916bde3d00539f0cfeb4e1b36e5aaf0c6683293223e97f` |
| [appcast.xml](https://github.com/Marios1111/lidpilot/releases/download/v2.0.3/appcast.xml) | `10518bd4715174cfa9d5a9431813c6741a39b792feaee51bece7701c52dd120d` |
| [LidPilot-2.0.3.md](https://github.com/Marios1111/lidpilot/releases/download/v2.0.3/LidPilot-2.0.3.md) | `e5036bd9a5f1663e1a8cadb175b57145d484e1f31cbfe717a7f575ccbb9daf9e` |
| [LidPilot-2.0.3.zip](https://github.com/Marios1111/lidpilot/releases/download/v2.0.3/LidPilot-2.0.3.zip) | `5f7683c97f844cbe26b609182255a96b3325a413c127bcd8b3214f4e6a7488fd` |
| [LidPilot-2.0.3.dmg](https://github.com/Marios1111/lidpilot/releases/download/v2.0.3/LidPilot-2.0.3.dmg) | `f8b607bf3016f5f9dd12ab067703b327093c6f054e4e01bdd472246a48f06349` |

### 2.0.4 build 24

| GitHub release asset | SHA-256 |
| --- | --- |
| [manifest.json](https://github.com/Marios1111/lidpilot/releases/download/v2.0.4/manifest.json) | `ac30e3fc08e5d5a897b17dc0bcd54fc1db6582686afdcc0de587622cef892614` |
| [appcast.xml](https://github.com/Marios1111/lidpilot/releases/download/v2.0.4/appcast.xml) | `c36351614b4a8ee491e06bbf194ac23fdf19bfa3941face3f219612a3e5c5b8b` |
| [LidPilot-2.0.4.md](https://github.com/Marios1111/lidpilot/releases/download/v2.0.4/LidPilot-2.0.4.md) | `828c91d5dfec47cc3edb42bb30558816cab62eb139aea5e30d6d92088146f2be` |
| [LidPilot-2.0.4.zip](https://github.com/Marios1111/lidpilot/releases/download/v2.0.4/LidPilot-2.0.4.zip) | `0da4ae4ea2224decf6a453ea4e0c3e49e75557a6e755dcc7d63ae60d7faa6d51` |
| [LidPilot-2.0.4.dmg](https://github.com/Marios1111/lidpilot/releases/download/v2.0.4/LidPilot-2.0.4.dmg) | `2693f0d9826122c616a65404cec8a02eafd165bffc8bcfca99796b3dcc48dcfa` |
