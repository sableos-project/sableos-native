# SPDX-License-Identifier: Apache-2.0
"""Docker runner boundaries with an injected CLI; no Docker/host build claimed."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch
from tools import docker_build as db

IMAGE = "sha256:" + "2" * 64
COMMIT = "a" * 40


class DockerBuildTest(unittest.TestCase):
    def test_command_errors_and_identity(self):
        with patch.object(db.subprocess, "run", return_value=Mock(returncode=0, stdout=" value\n")):
            self.assertEqual(db.command(["git"]), "value")
        with patch.object(db.subprocess, "run", return_value=Mock(returncode=1)):
            with self.assertRaisesRegex(db.Hold, "PREFLIGHT_COMMAND_FAILED"):
                db.command(["git"])
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            for responses, expected in (
                ([str(root), COMMIT, ""], COMMIT),
                ([str(root / "other")], "SOURCE_CHECKOUT_ROOT_REQUIRED"),
                ([str(root), "bad"], "SOURCE_COMMIT_REQUIRED"),
                ([str(root), COMMIT, "modified"], "SOURCE_DIRTY_KEEP_OWNER_WORK"),
            ):
                with patch.object(db, "command", side_effect=responses):
                    if expected == COMMIT:
                        self.assertEqual(db.identity(root), COMMIT)
                    else:
                        with self.assertRaisesRegex(db.Hold, expected):
                            db.identity(root)

    def test_image_pinning_and_no_configuration_disclosure(self):
        with patch.object(db, "command", return_value=json.dumps([IMAGE, "linux", "amd64"])) as run:
            self.assertEqual(db.image_identity("sable-q25-shell"), IMAGE)
            self.assertNotIn("{{json .}}", run.call_args.args[0])
        for selector in ("-bad", "image name", "image\n"):
            with self.assertRaisesRegex(db.Hold, "IMAGE_SELECTOR_INVALID"):
                db.image_identity(selector)
        for row in ({}, [], ["bad", "linux", "amd64"], [IMAGE, "linux", "arm64"], [IMAGE, "windows", "amd64"]):
            with patch.object(db, "command", return_value=json.dumps(row)):
                with self.assertRaises(db.Hold):
                    db.image_identity("image")

    def test_mounts_and_limits(self):
        command = db.invocation(Path("/source"), Path("/output"), IMAGE, 4)
        self.assertIn("--network=none", command)
        self.assertIn("--platform=linux/amd64", command)
        self.assertIn("--read-only", command)
        self.assertIn("--pull=never", command)
        self.assertIn("--cap-drop=ALL", command)
        self.assertIn("type=bind,src=/source,dst=/src,readonly", command)
        self.assertIn("type=bind,src=/output,dst=/work", command)
        self.assertNotIn("--privileged", command)
        self.assertNotIn("/var/run/docker.sock", " ".join(command))
        self.assertIn(IMAGE, command)

    def test_plan_build_failure_and_timeout_receipts(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "source"
            source.mkdir()
            output = root / "out"
            with patch.object(db, "identity", return_value=COMMIT), patch.object(db, "image_identity", return_value=IMAGE):
                plan = db.prepare(source, "image", output, 4)
                self.assertEqual(plan["disposition"], "PLAN_ONLY")
                self.assertFalse(output.exists())
                with self.assertRaisesRegex(db.Hold, "OUTPUT_MUST_BE_OUTSIDE_SOURCE"):
                    db.prepare(source, "image", source / "build", 4)
                with self.assertRaisesRegex(db.Hold, "JOBS_OUT_OF_RANGE"):
                    db.prepare(source, "image", output, 0)
                with self.assertRaisesRegex(db.Hold, "BIND_PATH_UNSUPPORTED"):
                    db.prepare(source, "image", root / "bad,name", 4)
                for outcome, code in ((Mock(returncode=0), 0), (Mock(returncode=2), 2),
                                      (subprocess.TimeoutExpired("docker", 1800), 124),
                                      (OSError("private detail"), 125)):
                    with patch.object(db.subprocess, "run", side_effect=outcome if isinstance(outcome, Exception) else None,
                                      return_value=outcome):
                        result = db.prepare(source, "image", output, 4, True)
                        self.assertEqual(result["exit_code"], code)
                        receipt = Path(result["output"]) / "build-result.json"
                        self.assertEqual(json.loads(receipt.read_text())["docker_image_id"], IMAGE)
                        self.assertTrue((receipt.parent / "source-commit").is_file())

    def test_cli_safe_diagnostics(self):
        with patch("sys.argv", ["tool", "--output", "/output"]):
            for error in (db.Hold("SOURCE_DIRTY_KEEP_OWNER_WORK"), OSError("private detail"),
                          ValueError("private detail"), subprocess.TimeoutExpired("private", 1)):
                with patch.object(db, "prepare", side_effect=error), contextlib.redirect_stdout(io.StringIO()) as out:
                    self.assertEqual(db.main(), 2)
                    self.assertNotIn("private", out.getvalue())
            with patch.object(db, "prepare", return_value={"disposition": "PLAN_ONLY"}), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(db.main(), 0)


if __name__ == "__main__":
    unittest.main()
