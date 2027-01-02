#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Build only Sable Health with the existing SableOS-native Docker SDK."""
import argparse
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_IMAGE = "sha256:225400419ab145d8f9583b773c86fec97b9ded3567302abf633c840fa7a797e2"
IMAGE_ID = re.compile(r"sha256:[0-9a-f]{64}")
SELECTOR = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/@-]{0,255}")


class Hold(Exception):
    """Fixed diagnostic without credentials or raw Docker output."""


def command(arguments):
    result = subprocess.run(arguments, capture_output=True, text=True, check=False, timeout=30)
    if result.returncode:
        raise Hold("PREFLIGHT_COMMAND_FAILED")
    return result.stdout.strip()


def identity(source):
    if Path(command(["git", "-C", str(source), "rev-parse", "--show-toplevel"])).resolve() != source:
        raise Hold("SOURCE_CHECKOUT_ROOT_REQUIRED")
    commit = command(["git", "-C", str(source), "rev-parse", "HEAD"])
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise Hold("SOURCE_COMMIT_REQUIRED")
    if command(["git", "-C", str(source), "status", "--porcelain"]):
        raise Hold("SOURCE_DIRTY_KEEP_OWNER_WORK")
    return commit


def image_identity(selector):
    if not SELECTOR.fullmatch(selector):
        raise Hold("IMAGE_SELECTOR_INVALID")
    row = json.loads(command(["docker", "image", "inspect", "--format",
                              "[{{json .Id}},{{json .Os}},{{json .Architecture}}]", selector]))
    if not isinstance(row, list) or len(row) != 3:
        raise Hold("SDK_IDENTITY_FORMAT")
    image, system, architecture = row
    if not isinstance(image, str) or not IMAGE_ID.fullmatch(image) or system != "linux" or architecture != "amd64":
        raise Hold("EXISTING_LINUX_AMD64_SDK_REQUIRED")
    # Never include full image configuration, environment or labels in reports.
    return image


def safe_path(path):
    path = path.expanduser().resolve()
    if any(character in str(path) for character in ("\n", "\r", ",")):
        raise Hold("BIND_PATH_UNSUPPORTED")
    return path


def invocation(source, work, image, jobs):
    return ["docker", "run", "--rm", "--platform=linux/amd64", "--pull=never", "--network=none",
            "--read-only", "--cap-drop=ALL", "--security-opt=no-new-privileges",
            "--pids-limit=512", "--cpus=" + str(jobs), "--memory=4g",
            "--user", f"{os.getuid()}:{os.getgid()}",
            "--tmpfs", "/tmp:rw,nosuid,size=256m",
            "--mount", f"type=bind,src={source},dst=/src,readonly",
            "--mount", f"type=bind,src={work},dst=/work",
            "--env", "HOME=/work/home", "--env", "CARGO_HOME=/work/cargo",
            "--env", "TMPDIR=/work/tmp", "--env", f"JOBS={jobs}",
            image, "/bin/sh", "/src/tools/container-build.sh"]


def prepare(source, selector, output, jobs, execute=False):
    source = safe_path(source)
    output = safe_path(output)
    if source == output or source in output.parents:
        raise Hold("OUTPUT_MUST_BE_OUTSIDE_SOURCE")
    if not 1 <= jobs <= 16:
        raise Hold("JOBS_OUT_OF_RANGE")
    commit = identity(source)
    image = image_identity(selector)
    plan = {"schema": 1, "source_commit": commit, "docker_image_id": image,
            "execution_host": socket.gethostname(),
            "target": "aarch64-alpine-linux-musl", "network": "none",
            "source_readonly": True, "device_install": False,
            "os_checkout_mounted": False, "jobs": jobs}
    if not execute:
        return plan | {"disposition": "PLAN_ONLY", "output_parent": str(output)}
    output.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix=f"sh-{commit[:12]}-", dir=output))
    for name in ("home", "cargo", "tmp"):
        (work / name).mkdir()
    (work / "source-commit").write_text(commit + "\n")
    # Resolving a tag once and running its immutable image ID prevents tag drift.
    (work / "build-plan.json").write_text(json.dumps(plan, indent=2) + "\n")
    try:
        with (work / "build.log").open("w") as log:
            result = subprocess.run(invocation(source, work, image, jobs), check=False,
                                    stdout=log, stderr=subprocess.STDOUT, timeout=1800)
            code = result.returncode
    except subprocess.TimeoutExpired:
        code = 124
    except OSError:
        code = 125
    state = "PASS_DOCKER_ARM64_BUILD_NOT_DEVICE_ACCEPTANCE" if code == 0 else "HOLD_DOCKER_BUILD"
    receipt = plan | {"disposition": state, "exit_code": code, "output": str(work)}
    (work / "build-result.json").write_text(json.dumps(receipt, indent=2) + "\n")
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT)
    parser.add_argument("--image", default=DEFAULT_IMAGE)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--build", action="store_true", help="Execute; default only inspects and prints a plan.")
    args = parser.parse_args()
    try:
        result = prepare(args.source, args.image, args.output, args.jobs, args.build)
        print(json.dumps(result, indent=2))
        return result.get("exit_code", 0)
    except (Hold, OSError, ValueError, subprocess.TimeoutExpired) as error:
        print("HOLD_SABLEHEALTH_DOCKER:", str(error) if isinstance(error, Hold) else "LOCAL_DOCKER_ERROR")
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
