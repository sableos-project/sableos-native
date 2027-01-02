#!/usr/bin/env python3
"""Exercise the actual rear binary: display-only frames, clean teardown, bad IPC.

Offscreen and no genuine input device. Physical rear display/touch remain
device qualification, not covered by this test.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def run_cycle(binary: str, invalid: bool) -> None:
    env = dict(os.environ)
    env.update(
        QT_QPA_PLATFORM="offscreen",
        QT_QUICK_BACKEND="software",
        QT_QPA_GENERIC_PLUGINS="evdevtouch:/dev/sable-no-such-input",
        MARATHON_BACK_TOUCH="/dev/sable-no-such-input",
        QT_FORCE_STDERR_LOGGING="1",
    )
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "rear.log"
        with log.open("wb") as stderr:
            child = subprocess.Popen(
                [binary, "--back-screen"], stdin=subprocess.PIPE,
                stdout=subprocess.DEVNULL, stderr=stderr, env=env,
            )
            try:
                assert child.stdin is not None
                payload = {
                    "time": "12:34", "date": "Test", "percent": "80%",
                    "touchEnabled": False,
                }
                child.stdin.write(json.dumps(payload).encode() + b"\n")
                child.stdin.flush()
                deadline = time.monotonic() + 20
                while time.monotonic() < deadline:
                    messages = log.read_text(errors="replace")
                    if "[SableRearScreen] frame-shown" in messages:
                        break
                    if child.poll() is not None:
                        raise AssertionError("rear renderer exited before showing a frame")
                    time.sleep(0.05)
                else:
                    raise AssertionError("rear frame did not appear")
                if child.poll() is not None:
                    raise AssertionError("rear renderer died while visible")
                # Inspect thread names only; no keystrokes or input devices read.
                for task in Path(f"/proc/{child.pid}/task").glob("*/comm"):
                    try:
                        assert "QEvdevTouch" not in task.read_text()
                    except FileNotFoundError:
                        continue
                if invalid:
                    child.stdin.write(b"not-json\n")
                    child.stdin.flush()
                child.stdin.close()
                expected = 1 if invalid else 0
                assert child.wait(timeout=15) == expected, "unexpected rear child exit status"
                messages = log.read_text(errors="replace")
                assert "touch-acquired" not in messages, "display-only mode opened touch"
                assert "evdevtouch" not in messages.lower(), "generic evdev plugin unexpectedly loaded"
                for diagnostic in ("Binding loop detected", "ReferenceError:", "TypeError:",
                                   "Unable to assign", "Cannot assign", "is not a function"):
                    assert diagnostic not in messages, "rear QML diagnostic: " + diagnostic
            except (AssertionError, OSError, subprocess.TimeoutExpired):
                print(log.read_text(errors="replace"), file=sys.stderr)
                raise
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait(timeout=5)


if __name__ == "__main__":
    for bad in (False, False, True):
        run_cycle(sys.argv[1], bad)
    print("PASS: actual offscreen rear renderer creates frames, exits cleanly and rejects malformed state")
