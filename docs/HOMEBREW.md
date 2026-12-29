# Homebrew distribution

Homebrew is an installation path for the signed, notarized Apple Silicon
release. It supports macOS 15 and later. The verified stable cask is published in
[Marios1111/homebrew-tap](https://github.com/Marios1111/homebrew-tap). Its checksum
matches the immutable signed/notarized stable DMG. See
[Release verification](VERIFICATION.md) for evidence and boundaries.

The cask is generated from the final release manifest and the exact local DMG
whose SHA-256 is recorded there. The generator accepts only a non-profiled
stable release with approved hardware validation, validates the versioned
GitHub Release asset URL, and hashes the DMG again before rendering the cask.
Both the tag and the filename use Homebrew's `#{version}` interpolation so
Homebrew can distinguish releases. The cask pins the full DMG checksum.
These checks do not authenticate the manifest or independently verify
Developer ID signing, notarization or Gatekeeper acceptance. Those remain release-pipeline and
supported-Mac checks. After publishing a release, fetch the GitHub DMG back and
compare its SHA-256 to the manifest before publishing or announcing the cask.

```sh
# Replace these placeholders with the exact final stable stage, published asset URL,
# and a new path in the intended tap checkout before running the generator.
MANIFEST_PATH="<final-stable-stage>/manifest.json"
DMG_PATH="<final-stable-stage>/LidPilot-<version>.dmg"
GITHUB_DMG_URL="<versioned-GitHub-Release-DMG-URL>"
CASK_PATH="<tap-checkout>/Casks/lidpilot.rb"

ruby scripts/generate_homebrew_cask.rb \
  --manifest "$MANIFEST_PATH" \
  --dmg "$DMG_PATH" \
  --download-url "$GITHUB_DMG_URL" \
  --output "$CASK_PATH"
```

## Install

```sh
brew install --cask Marios1111/tap/lidpilot
```

Review the [project cask](https://github.com/Marios1111/homebrew-tap/blob/HEAD/Casks/lidpilot.rb)
before installing. Using the full name grants trust to that cask. Adding the
tap alone may leave the short name unavailable. See [Homebrew tap trust](https://docs.brew.sh/Tap-Trust).

The output file must not already exist. The generator refuses RCs, profile
builds, unapproved hardware validation, malformed release metadata, mismatched
DMG bytes, and non-versioned or non-GitHub URLs. It does not create releases,
upload assets, publish a tap, or change Gatekeeper settings. Before a cask is
published, run Homebrew's current `brew audit --cask` and `brew style` checks on
the generated file, then verify Gatekeeper accepts the exact signed and
notarized DMG on a supported Mac. Do not use `--no-quarantine` or ask users to
bypass Gatekeeper.

## Choose an update method

**Sparkle** is the default in this source version, including on Homebrew
installs. LidPilot keeps an explicit choice of **Homebrew** or **Manual**.
Versions through 2.0.5 may select Homebrew based on how you installed the app.
You can switch to **Sparkle** in **Settings → Updates** on those versions too.

For in-app updates, keep the lid open, turn off Agent Tasks and all sessions,
and resolve any recovery warning. Once Off, choose **Check for Updates…**.
LidPilot manages the helper and leaves Launch at login alone. You confirm
installation even when automatic checks are on. A Sparkle update replaces
the app without updating Homebrew’s receipt. Use only one updater per release.

Selecting Homebrew or Manual turns off Sparkle checks and installation.
The cask retains `auto_updates true` because the app supports in-app updates.
Use `--greedy` when upgrading it through Homebrew.

After the native cleanup below, update an existing installation with:

```sh
brew update
brew upgrade --cask --greedy Marios1111/tap/lidpilot
```

Open LidPilot after replacement. It starts Off; enable its helper again for
closed-lid modes and restore Launch at login if desired.

## Required cleanup before Homebrew removal or replacement

Homebrew's supported cask uninstall hooks cannot enforce LidPilot's app-owned
cleanup. The available official `uninstall_preflight_steps` are declarative
file operations, while the legacy Ruby preflight hook is private API and is
rejected for official casks. The cask therefore has no automatic guard.
Directly running `brew uninstall --cask lidpilot` without this preparation is
unsupported and unsafe: removing the app bundle first can leave helper
registration or sleep-control state unresolved.

With the lid open, use the normal app UI and complete the same sequence as
[Uninstalling LidPilot](UNINSTALL.md):

1. Choose **Turn Off** or **Turn Off All Requests**, including Agent Tasks,
   and wait until LidPilot confirms cleanup.
2. For an uninstall, [remove any LidPilot hooks and CLI link](DEVELOPER_TOOLS.md)
   while the app is still installed. Keep them for an upgrade in place.
3. In **Settings → General**, disable **Launch at login**.
4. In **Settings → Helper & Recovery**, choose **Remove Helper…** if installed and confirm.
5. Wait for LidPilot to report the helper removed, then quit the app normally.
6. Only then run `brew uninstall --cask lidpilot`, or run the Homebrew upgrade
   or reinstall that will replace the bundle.

Versions **2.0.0 and 2.0.1** have a quit bug for Homebrew/manual ownership. If
the app is Off, the helper is removed and no update is running, but Quit shows
“Finish the update with the lid open,” temporarily select **Sparkle** in
Settings → Updates and quit normally. Do not start an in-app update. After
upgrading to **2.0.2 or later**, restore **Homebrew** as the update method.
The corrected versions quit normally with Homebrew selected.

If LidPilot cannot launch or reports **Recovery required**, do not remove or
replace the app bundle. Follow [Recovery](RECOVERY.md) or ask a maintainer to
review the observed state. Homebrew does not remove helper registrations,
change `pmset`, or repair LidPilot's recovery journal.

The cask intentionally adds no CLI, global shortcut, `sudo` command, launchd
removal, or `zap` cleanup. The app provides opt-in CLI installation and global
shortcuts separately; the cask does not change shell configuration or system
permissions. See the [Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)
and [Homebrew FAQ](https://docs.brew.sh/FAQ) for current cask/update behavior.
