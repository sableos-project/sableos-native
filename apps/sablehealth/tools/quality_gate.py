#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run strict build/security checks with diagnostics and fail-closed Git scans."""
import json
import os
import re
import subprocess
import sys
import tempfile

ANSI = re.compile(r"\x1b\[[0-9;]*[a-zA-Z]")
WARNING = re.compile(
    r"\bwarning(?:\[[^]]+\])?\s*:|\bCMake Warning\b|"
    r"Detected locale .*not UTF-8|Qt depends on a UTF-8 locale",
    re.IGNORECASE,
)
SCAN_ERROR = re.compile(
    r"\b(?:ERR|WRN|FTL|fatal:|error=)\b|\b(?:fatal|error|warning):|"
    r"stderr is not empty|Unknown SCM platform", re.IGNORECASE,
)
SCAN_COUNT = re.compile(r"\b[1-9][0-9]* commits? scanned\b|\bscanned [1-9][0-9]* commits?\b",
                        re.IGNORECASE)


def run_checked(command, secret_scan=False):
    failed = False
    clean = False
    count = False
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace") as child:
        for line in child.stdout:
            print(line, end="", flush=True)
            plain = ANSI.sub("", line)
            failed |= bool((SCAN_ERROR if secret_scan else WARNING).search(plain))
            if secret_scan:
                clean |= "no leaks found" in plain.lower()
                count |= bool(SCAN_COUNT.search(plain))
        rc = child.wait()
    if rc or failed or (secret_scan and not (clean and count)):
        print("HOLD_QUALITY_GATE: command failed, emitted a diagnostic, or lacks scan completion",
              file=sys.stderr)
        return 1
    print("PASS_COMPLETE_SECRET_SCAN" if secret_scan else "PASS_WARNING_FREE_COMMAND", flush=True)
    return 0


def history_complete():
    # Refuse a shallow checkout and verify every object reachable from the refs
    # used by the original full-history scanner. Never lazily fetch while scanning.
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1")
    shallow = subprocess.check_output(["git", "rev-parse", "--is-shallow-repository"],
                                      text=True, env=env).strip()
    if shallow != "false":
        return False
    with tempfile.TemporaryFile() as err:
        with subprocess.Popen(["git", "rev-list", "--objects", "--missing=print", "--all", "HEAD"],
                              stdout=subprocess.PIPE, stderr=err, env=env) as child:
            missing = False
            seen = False
            for line in child.stdout:
                missing |= line.startswith(b"?")
                seen = True
            rc = child.wait()
        err.seek(0)
        return seen and not missing and rc == 0 and not err.read(1)


def main(args):
    if len(args) < 2:
        return 2
    if args[0] == "run":
        return run_checked(args[1:])
    if args[0] == "log" and len(args) == 2:
        with open(args[1], encoding="utf-8", errors="replace") as log:
            if any(WARNING.search(ANSI.sub("", line)) for line in log):
                print("HOLD_WARNING_IN_BUILD_LOG", file=sys.stderr)
                return 1
        print("PASS_WARNING_FREE_BUILD_LOG", flush=True)
        return 0
    if args[0] == "secrets" and len(args) == 2:
        try:
            if not history_complete():
                raise ValueError("shallow or incomplete Git object history")
            print("PASS_COMPLETE_GIT_HISTORY", flush=True)
            with tempfile.TemporaryDirectory(prefix="sablehealth-secret-scan-") as private:
                report = os.path.join(private, "findings.json")
                status = run_checked([args[1], "git", "--redact", "--exit-code", "1",
                                      "--platform", "github", "--log-opts=--full-history --all HEAD",
                                      "--report-format", "json", "--report-path", report, "."], secret_scan=True)
                if os.path.isfile(report):
                    with open(report, encoding="utf-8") as stream:
                        data = json.load(stream)
                    for finding in data or []:
                        # Never emit Match, Secret, Description, or raw snippets.
                        safe = {key: finding.get(key) for key in ("RuleID", "File", "StartLine", "Commit")}
                        print("SECRET_FINDING_METADATA=" + json.dumps(safe, ensure_ascii=True))
                    if data:
                        return 1
                return status
        except (OSError, ValueError, subprocess.SubprocessError):
            print("HOLD_INCOMPLETE_GIT_HISTORY_OR_SCANNER", file=sys.stderr)
            return 1
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
