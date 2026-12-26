#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
DERIVED_DATA="${LIDPILOT_DERIVED_DATA:-/private/tmp/lidpilot-${UID}/DerivedData}"
APP_PATH="$DERIVED_DATA/Build/Products/Debug/LidPilot.app"

# Execute the actual Debug app with mock controls, then require verified mock
# cleanup and normal process exit. This is not a hardware or accessibility test.
python3 - "$APP_PATH" "$ROOT_DIR/build/native-previews" <<'PY'
import os
import pathlib
import subprocess
import sys

app = pathlib.Path(sys.argv[1])
output = pathlib.Path(sys.argv[2])
executable = app / 'Contents/MacOS/LidPilot'
if not executable.is_file():
    raise SystemExit('Build Debug before running the native smoke test.')
signature = subprocess.run(['/usr/bin/codesign', '-d', '--verbose=2', str(app)],
                           capture_output=True, text=True)
if signature.returncode or 'Signature=adhoc' not in signature.stderr:
    raise SystemExit('This smoke test requires the local ad-hoc Debug build.')
if not any(b'LIDPILOT_PREVIEW_CAPTURE_DIR' in binary.read_bytes()
           for binary in (app / 'Contents/MacOS').iterdir() if binary.is_file()):
    raise SystemExit('The Debug-only mock UI harness is missing; refusing to launch.')
output.mkdir(parents=True, exist_ok=True)
previous = {p.name: p.stat().st_mtime_ns for p in output.glob('*.png')}
environment = os.environ.copy()
environment.pop('LIDPILOT_CONTROL_TESTING', None)
environment.update(LIDPILOT_UI_TESTING='1', LIDPILOT_PREVIEW_CAPTURE_DIR=str(output))
try:
    result = subprocess.run([str(executable)], env=environment, capture_output=True,
                            text=True, timeout=45)
except subprocess.TimeoutExpired:
    raise SystemExit('The isolated preview did not exit after cleanup within 45 seconds.')
(output / 'smoke.log').write_text(result.stdout + result.stderr)
if result.returncode or 'Native mock views rendered; session ended Off.' not in result.stdout:
    raise SystemExit('Native mock smoke failed; see build/native-previews/smoke.log.')
names = ['panel-off-light', 'panel-off-dark', 'panel-active', 'keep-screen-on', 'keep-mac-running', 'settings', 'welcome',
         'panel-duration-indefinite', 'panel-duration-custom', 'panel-duration-until', 'panel-active-indefinite', 'panel-paused',
         'settings-duration-custom', 'settings-duration-until', 'settings-duration-expired',
         'settings-desktop-availability', 'panel-desktop-availability',
         'panel-lock-prevention-selected', 'panel-desktop-availability-dark',
         'panel-tasks-light', 'panel-tasks-dark', 'panel-agent-ready', 'panel-agent-visible-while-on', 'panel-agent-hidden',
         'settings-agents-new', 'settings-agents-unreadable', 'settings-agents-retry', 'settings-agents-enable',
         'settings-agents-waiting', 'settings-agents-working',
         'settings-agents', 'settings-agents-dark', 'settings-developer', 'settings-developer-dark', 'settings-shortcuts', 'settings-updates', 'settings-diagnostics',
         'product-off', 'product-follow-lid', 'product-keep-screen-on', 'product-keep-mac-running',
         'panel-active-dark', 'panel-recovery', 'panel-recovery-dark', 'panel-unverified', 'panel-unverified-dark',
         'settings-dark', 'settings-safety', 'settings-safety-dark', 'settings-helper', 'settings-helper-dark',
         'settings-shortcuts-dark', 'settings-updates-dark', 'settings-diagnostics-dark', 'welcome-dark']
for name in names:
    path = output / (name + '.png')
    if not path.is_file() or path.stat().st_mtime_ns == previous.get(path.name):
        raise SystemExit(f'Native mock smoke did not render a fresh {path.name}.')
    with path.open('rb') as image:
        if image.read(8) != b'\x89PNG\r\n\x1a\n':
            raise SystemExit(f'Invalid preview image: {path.name}.')
print(f'Verified {len(names)} fresh native previews.')
print('Actual Debug app: mock activation, cleanup, rendering, and normal exit passed.')
print('Native menu/Form rendering, interaction, VoiceOver, and hardware remain separate checks.')
PY
