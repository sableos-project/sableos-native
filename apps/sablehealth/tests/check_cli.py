#!/usr/bin/env python3
"""Run the real native binary and assert exact CLI exit codes."""
import os
import subprocess
import sys


def expect(executable, expected, *arguments):
    result = subprocess.run(
        [executable, *arguments], capture_output=True, text=True, input="", timeout=10,
        env=os.environ | {"DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent-sablehealth-test-bus"},
    )
    if result.returncode != expected:
        raise AssertionError(
            f"{arguments}: expected {expected}, got {result.returncode}\n{result.stderr}"
        )
    if expected == 0 and ("--help" in arguments or "--version" in arguments):
        if "--version" in arguments and "1.0.0" not in result.stdout:
            raise AssertionError("unexpected app version")
        if not result.stdout.strip():
            raise AssertionError(f"{arguments}: missing CLI output")


def main():
    executable = sys.argv[1]
    for size in ("bad", "411x411x411", "badx411", "411xbad", "239x411",
                 "411x239", "4097x411", "411x4097"):
        expect(executable, 2, "--smoke-test", "--size", size)
    expect(executable, 3, "--check-keyring")
    expect(executable, 0, "--help")
    expect(executable, 0, "--version")
    expect(executable, 0, "--smoke-test")
    expect(executable, 2, "--google-health-session")
    expect(executable, 2, "--google-health-session", "--smoke-test")
    print("PASS_SH_N1_CLI_BOUNDARIES")


if __name__ == "__main__":
    main()
