# SPDX-License-Identifier: Apache-2.0
import contextlib
import io
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import quality_gate


class QualityGateTest(unittest.TestCase):
    def test_command_diagnostics(self):
        for message, rc, expected in [
            ("clean build", 0, 0),
            ("file.cpp:42: warning: deprecated", 0, 1),
            ("Warning: Main.qml: invalid property", 0, 1),
            ("warning[license-not-encountered]: unused", 0, 1),
            ("CMake Warning at x:1", 0, 1),
            ("Qt depends on a UTF-8 locale", 0, 1),
            ("clean output", 3, 1),
        ]:
            with self.subTest(message=message), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(quality_gate.run_checked(
                    [sys.executable, "-c", f"print({message!r}); raise SystemExit({rc})"]), expected)

    def test_scanner_requires_complete_clean_result(self):
        for output, rc, expected in [
            ("12 commits scanned\nno leaks found", 0, 0),
            ("ERR [git] fatal: missing object\n2 commits scanned\nno leaks found", 0, 1),
            ("2 commits scanned\nno leaks found", 1, 1),
            ("no leaks found", 0, 1),
            ("0 commits scanned\nno leaks found", 0, 1),
            ("2 commits scanned", 0, 1),
        ]:
            with self.subTest(output=output), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(quality_gate.run_checked(
                    [sys.executable, "-c", f"print({output!r}); raise SystemExit({rc})"],
                    secret_scan=True), expected)

    def test_missing_history_blob_is_rejected(self):
        old = Path.cwd()
        with tempfile.TemporaryDirectory() as temp:
            try:
                os.chdir(temp)
                def git(*args):
                    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL, text=True).strip()
                git("init", "-q")
                Path("file").write_text("fixture only")
                git("add", "file")
                git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "-c", "commit.gpgsign=false", "commit", "-qm", "fixture")
                self.assertTrue(quality_gate.history_complete())
                blob = git("rev-parse", "HEAD:file")
                Path(".git/objects", blob[:2], blob[2:]).unlink()
                self.assertFalse(quality_gate.history_complete())
            finally:
                os.chdir(old)


if __name__ == "__main__":
    unittest.main()
