#!/usr/bin/env python3
"""Actual app/CLI integration with Debug-only mock power controls. No helper install."""
import json
import os
import plistlib
from pathlib import Path
import pty
import select
import signal
import socket
import subprocess
import sys
import tempfile
import time
import uuid

if not __debug__:
    raise SystemExit("CLI smoke tests require Python assertions. Remove -O and PYTHONOPTIMIZE.")

root = Path(__file__).resolve().parents[1]
derived = Path(os.environ.get("LIDPILOT_DERIVED_DATA", f"/private/tmp/lidpilot-{os.getuid()}/DerivedData"))
bundle = derived / "Build/Products/Debug/LidPilot.app"
app = bundle / "Contents/MacOS/LidPilot"
cli = bundle / "Contents/MacOS/lidpilot-cli"
signature = subprocess.run(["codesign", "-d", "--verbose=2", str(bundle)], capture_output=True, text=True)
assert signature.returncode == 0 and "Signature=adhoc" in signature.stderr
assert cli.is_file() and not os.path.samefile(app, cli)
assert any(b"LIDPILOT_CONTROL_TESTING" in data and b"LIDPILOT_PREVIEW_ID" in data
           for path in app.parent.iterdir() if path.is_file() and path != cli
           for data in (path.read_bytes(),))
assert b"--preview" in cli.read_bytes() and b"LIDPILOT_PREVIEW_ID" in cli.read_bytes()


def invoke(*args, expected=0, payload=None):
    result = subprocess.run([str(cli), "--preview", *args], env=environment, input=payload,
                            capture_output=True, text=True, timeout=10)
    assert result.returncode == expected, (args, result.returncode, result.stdout, result.stderr)
    return result


def status():
    return json.loads(invoke("status", "--json").stdout)["status"]


def hook(event, turn="turn", **fields):
    payload = {"hook_event_name": event, "session_id": "smoke", "turn_id": turn,
               "prompt": "DO-NOT-EXPORT", "transcript_path": "/private/DO-NOT-EXPORT", **fields}
    result = invoke("hook", "codex", "--adapter-version", "0.154.0", payload=json.dumps(payload))
    assert result.stdout.strip() == "{}"


def hook_reply(*, compact):
    # Inspect the actual legacy and compact responses. Provider stdout is
    # intentionally neutral in both cases. Swift Date uses the 2001 epoch.
    now = time.time() - 978307200
    event = dict(source="codex", adapterVersion="0.154.0", eventName="SessionStart",
                 sessionID="reply-test", capturedAt=now, nonce=str(uuid.uuid4()))
    request = dict(schemaVersion=1, operation="hook", sentAt=now, hook=event)
    if compact:
        request["omitHookStatus"] = True
    data = json.dumps(request).encode()
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(2)
        client.connect(str(endpoint))
        client.sendall(len(data).to_bytes(4, "big") + data)
        with client.makefile("rb") as stream:
            length = int.from_bytes(stream.read(4), "big")
            assert 0 < length <= 256 * 1024
            return json.loads(stream.read(length))


def tty_command(command, input_bytes, expected, *, expect_pause=False):
    child, terminal = pty.fork()
    if child == 0:
        os.execve(str(cli), [str(cli), "--preview", "run", "--mode", "display", "--", "/bin/sh", "-c", command], environment)
    output = b""
    reaped = False
    paused = False
    try:
        end = time.monotonic() + 8
        while b"READY" not in output and time.monotonic() < end:
            if select.select([terminal], [], [], 0.2)[0]:
                output += os.read(terminal, 4096)
        assert b"READY" in output, output
        os.write(terminal, input_bytes)
        while time.monotonic() < end:
            pid, result = os.waitpid(child, os.WNOHANG | os.WUNTRACED)
            if pid:
                if os.WIFSTOPPED(result):
                    os.kill(child, signal.SIGCONT)
                    assert expect_pause and not paused, "Unexpected CLI suspension"
                    paused = True
                    continue
                reaped = True
                assert paused == expect_pause, "Command suspension did not reach its wrapper"
                assert os.waitstatus_to_exitcode(result) == expected, (result, output)
                return
            if select.select([terminal], [], [], 0.1)[0]:
                try:
                    output += os.read(terminal, 4096)
                except OSError:
                    pass
        raise AssertionError("TTY command did not complete")
    finally:
        os.close(terminal)
        if not reaped:
            try:
                os.kill(child, signal.SIGTERM)
            except ProcessLookupError:
                pass


preview_id = str(uuid.uuid4()).upper()
endpoint = Path(f"/private/tmp/lidpilot-preview-{preview_id}/preview.sock")
with tempfile.TemporaryDirectory(prefix="lidpilot-cli-smoke-", dir="/private/tmp") as directory:
    environment = dict(os.environ, LIDPILOT_UI_TESTING="1", LIDPILOT_CONTROL_TESTING="1",
                       LIDPILOT_PREVIEW_ID=preview_id, HOME=directory, CFFIXED_USER_HOME=directory)
    environment.pop("LIDPILOT_PREVIEW_CAPTURE_DIR", None)
    endpoint.parent.mkdir(mode=0o700)
    with open(Path(directory) / "app.log", "w") as log:
        process = subprocess.Popen([str(app)], env=environment, stdout=log, stderr=log)
        try:
            end = time.monotonic() + 10
            ready = False
            while time.monotonic() < end and process.poll() is None:
                if not endpoint.is_socket():
                    time.sleep(0.1)
                    continue
                check = subprocess.run([str(cli), "--preview", "status"], env=environment, capture_output=True, timeout=2)
                if check.returncode == 0:
                    ready = True
                    break
                time.sleep(0.1)
            assert ready, Path(log.name).read_text()
            assert status()["phase"] == "off"
            with (bundle / "Contents/Info.plist").open("rb") as info:
                expected_build = plistlib.load(info)["CFBundleVersion"]
            assert status()["appBuild"] == expected_build
            blocked = hook_reply(compact=True)
            assert blocked["code"] == 78 and "status" not in blocked
            started = json.loads(invoke("start", "--mode", "display", "--for", "30s").stdout)["status"]
            assert started["effectiveMode"] == "display"
            invoke("run", "--mode", "closed", "--", "/bin/sh", "-c", "exit 23", expected=23)
            assert status()["manualDeadline"] == started["manualDeadline"]
            assert status()["effectiveMode"] == "display"
            invoke("stop")
            invoke("tasks", "arm")
            hook("SessionStart")
            assert status()["phase"] == "off"
            hook("UserPromptSubmit")
            first = status()
            initial_report = Path(directory) / "first-task.json"
            invoke("diagnostics", "--output", str(initial_report))
            initial = json.loads(initial_report.read_text())["diagnostics"]
            assert [row["state"] for row in initial[-2:]] == ["starting", "active"]
            for index in range(24):
                hook("PreToolUse", tool_use_id=f"check-{index}")
            renewed = status()
            assert renewed["workloads"][0]["sequence"] == first["workloads"][0]["sequence"] + 24
            assert renewed["generation"] == first["generation"] + 24 and renewed["helper"]["leaseActive"]
            renewal_report = Path(directory) / "renewals.json"
            invoke("diagnostics", "--output", str(renewal_report))
            assert json.loads(renewal_report.read_text())["diagnostics"] == initial
            hook("SubagentStart", agent_id="child")
            legacy = hook_reply(compact=False)
            compact = hook_reply(compact=True)
            assert legacy["code"] == compact["code"] == 0 and legacy["message"] == compact["message"]
            assert len(legacy["status"]["workloads"]) == 2 and "status" not in compact
            hook("PermissionRequest")
            waiting = status()
            assert any(r["state"] == "waiting" for r in waiting["workloads"]), waiting
            hook("Stop")
            hook("PreToolUse", tool_use_id="continued")
            assert status()["phase"] == "active"
            hook("SubagentStop", agent_id="child")
            hook("Stop")
            time.sleep(3.3)
            settled = status()
            assert settled["phase"] == "off", (settled["phase"], [r["state"] for r in settled["workloads"]])
            report = Path(directory) / "report.json"
            invoke("diagnostics", "--output", str(report))
            assert "DO-NOT-EXPORT" not in report.read_text()
            completed = json.loads(report.read_text())["diagnostics"]
            assert completed[:len(initial)] == initial and completed[-1]["state"] == "off"
            assert json.loads(invoke("diagnostics", "--output", str(report), expected=73).stderr)["code"] == 73
            invoke("stop")
            hook("PreToolUse", tool_use_id="late")
            assert status()["phase"] == "off" and not status()["integrationsArmed"]
            tty_command('printf "READY\\n"; read answer; test "$answer" = hello; exit 7', b"hello\n", 7)
            tty_command('printf "READY\\n"; exec /bin/sleep 30', b"\x03", 130)
            tty_command('printf "READY\\n"; kill -STOP $$; exit 31', b"", 31, expect_pause=True)
            invoke("run", "--mode", "display", "--", "/bin/sh", "-c", "kill -TERM $$", expected=143)
            assert status()["phase"] == "off"
            invoke("install", "--directory", directory)
            invoke("install", "--directory", directory, expected=73)
            invoke("uninstall", "--directory", directory)
            config = Path(directory) / "hooks.json"
            config.write_text('{"custom":true,"hooks":{"Stop":[{"hooks":[{"type":"command","command":"existing"}]}]}}')
            original = json.loads(config.read_text())
            for action in ["install", "install", "remove"]:
                invoke("hooks", action, "codex", "--config", str(config), "--adapter-version", "0.154.0")
            assert json.loads(config.read_text()) == original
            if "--sustained-hooks" in sys.argv:
                invoke("start", "--mode", "closed", "--for", "2h")
                invoke("tasks", "arm")
                hook("UserPromptSubmit", turn="busy")
                end = time.monotonic() + 65
                sequence = 0
                while time.monotonic() < end:
                    hook("PreToolUse", turn="busy", tool_use_id=f"busy-{sequence}")
                    sequence += 1
                    time.sleep(1)
                # No status request during this interval: it would renew the
                # lease and mask timer starvation from frequent hook events.
                assert status()["phase"] == "active"
                invoke("stop")
                print("PASS: 65 seconds of continuous hooks do not starve the helper heartbeat.")
            print("PASS: real CLI/app IPC, overlapping requests, hooks/continuation/subtasks, privacy, Off, exit status, TTY input/Ctrl-C/pause/resume, reversible install/config.")
        finally:
            try:
                if process.poll() is None:
                    try:
                        if ready:
                            invoke("stop")
                    finally:
                        process.terminate()
                        process.wait(timeout=10)
            finally:
                if process.poll() is not None:
                    if endpoint.is_socket():
                        endpoint.unlink()
                    endpoint.parent.rmdir()
