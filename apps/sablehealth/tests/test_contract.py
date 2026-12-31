#!/usr/bin/env python3
"""Exercise the real contract checker on the checked-in source and isolated mutations."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import shutil
import tempfile
import unittest
from unittest.mock import patch

from tools import check_contract


ROOT = Path(__file__).resolve().parents[1]


class ContractTest(unittest.TestCase):
    def test_repository_contract(self):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            runpy.run_path(str(ROOT / "tools/check_contract.py"), run_name="__main__")
        self.assertIn("PASS_SH_N1_STATIC_CONTRACT", out.getvalue())

    def check_mutation(self, path, change, label):
        with tempfile.TemporaryDirectory() as folder:
            candidate = Path(folder)
            for relative in (
                "manifest.json", "core/Cargo.toml", "core/Cargo.lock",
                "core/src/lib.rs", "core/src/summary.rs", "core/src/provider.rs", "core/src/provenance.rs", "core/src/history.rs", "core/src/analytics.rs", "src/Core.h", "src/HealthModel.h",
                "qml/HealthApp.qml", "sonar-project.properties",
                json.loads((ROOT / "manifest.json").read_text())["icon"],
            ):
                destination = candidate / relative
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / relative, destination)
            target = candidate / path
            target.write_text(change(target.read_text()))
            with patch.object(check_contract, "ROOT", candidate):
                with self.assertRaisesRegex(SystemExit, f"HOLD_CONTRACT: {label}"):
                    check_contract.main()

    def test_manifest_access_boundaries(self):
        def manifest_update(field, value):
            def change(text):
                manifest = json.loads(text)
                manifest[field] = value
                return json.dumps(manifest)
            return change

        for field, value, label in (
            ("id", "wrong-app", "app identity"),
            ("version", "9.9.9", "version"),
            ("permissions", ["network"], "no permissions"),
            ("permissionReasons", {"network": "unexpected"}, "no permissions"),
            ("handlesUriSchemes", ["unexpected"], "no URI handlers"),
            ("deepLinks", ["unexpected"], "no URI handlers"),
            ("testedOn", {"widths": [411], "inputModes": []}, "unqualified device status"),
            ("testedOn", {"widths": [], "inputModes": ["touch"]}, "unqualified device status"),
            ("entryPoint", "Absent.qml", "entry point"),
        ):
            with self.subTest(field=field, value=value):
                self.check_mutation("manifest.json", manifest_update(field, value), label)

    def test_source_and_identity_boundaries(self):
        cases = (
            ("src/Core.h", lambda s: s.replace("sh_widget_count", "sh_wrong_count"), "ABI symbol set"),
            ("core/src/lib.rs", lambda s: s.replace("static WIDGETS: [&CStr; 20]", "static WIDGETS: [&CStr; 21]"), "catalog"),
            ("core/src/lib.rs", lambda s: s + "\n// unsafe {", "unsafe blocks"),
            ("src/HealthModel.h", lambda s: s + "\nQ_PROPERTY(bool demo)", "live-only product"),
            ("qml/HealthApp.qml", lambda s: s.replace("HealthModel.sessionStatus", "missingStatus"), "UI contract"),
            ("qml/HealthApp.qml", lambda s: s.replace("#2E9BD6", "#000000"), "Sable palette"),
            ("sonar-project.properties", lambda s: s.replace("sableos-project_sablehealth", "wrong"), "Sonar identity"),
            ("core/Cargo.toml", lambda s: s + "\n[dependencies]\n", "no Rust dependency section"),
            ("core/Cargo.lock", lambda s: s.replace('name = "sablehealth-core"', 'name = "wrong"'), "no Rust dependencies"),
        )
        for path, change, label in cases:
            with self.subTest(path=path, label=label):
                self.check_mutation(path, change, label)


if __name__ == "__main__":
    unittest.main()
