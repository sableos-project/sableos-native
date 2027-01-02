#!/usr/bin/env python3
"""Static SH-N1 contract checks, not native compilation or runtime tests."""
import json
import pathlib
import re
import tomllib
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[1]


def need(condition, label):
    if not condition:
        raise SystemExit(f"HOLD_CONTRACT: {label}")


def main():
    need(not (ROOT / "manifest.json").exists(), "no Marathon runner manifest")
    manifest = json.loads((ROOT / "development-manifest.json").read_text())
    cargo = tomllib.loads((ROOT / "core/Cargo.toml").read_text())
    lock = tomllib.loads((ROOT / "core/Cargo.lock").read_text())
    need(manifest["id"] == "sablehealth", "app identity")
    need(manifest["launchMode"] == "native-desktop", "native desktop launch")
    need(manifest["categories"] == ["Utility"], "desktop category")
    need(manifest["version"] == cargo["package"]["version"] == "1.0.0", "version")
    need(not manifest["permissions"] and not manifest["permissionReasons"], "no permissions")
    need(not manifest["handlesUriSchemes"] and not manifest["deepLinks"], "no URI handlers")
    need(not manifest["testedOn"]["widths"] and not manifest["testedOn"]["inputModes"], "unqualified device status")
    need(manifest["entryPoint"] == "qml/Main.qml", "entry point")
    need((ROOT / manifest["entryPoint"]).is_file(), "entry point")
    desktop = set((ROOT / "sablehealth.desktop").read_text().splitlines())
    need({"Type=Application", "Exec=/usr/bin/sablehealth", "TryExec=/usr/bin/sablehealth",
          "Icon=sablehealth", "Categories=Utility;"} <= desktop, "desktop entry")
    need(ET.parse(ROOT / manifest["icon"]).getroot().tag.endswith("svg"), "icon XML")
    need(len(lock["package"]) == 1 and lock["package"][0]["name"] == cargo["package"]["name"], "no Rust dependencies")
    need("dependencies" not in cargo, "no Rust dependency section")
    rust = "\n".join(p.read_text() for p in sorted((ROOT / "core/src").glob("*.rs")))
    headers = (ROOT / "src/Core.h").read_text()
    exports = set(re.findall(r'pub extern "C" fn (sh_[a-z_]+)\(', rust))
    declarations = set(re.findall(r'\b(sh_[a-z_]+)\(', headers))
    need(exports == declarations and len(exports) == 19, "ABI symbol set")
    need("static WIDGETS: [&CStr; 20]" in rust and "const DEFAULTS: [i32; 4] = [0, 1, 3, 5]" in rust, "catalog")
    need(not re.search(r"\bunsafe\s*\{", rust), "unsafe blocks")
    need("Q_PROPERTY(bool demo" not in (ROOT / "src/HealthModel.h").read_text() and "sh_range_demo" not in rust, "live-only product")
    qml = (ROOT / "qml/HealthApp.qml").read_text()
    for required in ("Dashboard", "Sleep", "Move", "Vitals", "Trends", "Sources", "Settings", "HealthModel.sessionStatus"):
        need(required in qml, f"UI contract {required}")
    need(not re.search(r"\b(?:quickDay|dayToolbar)\b", qml), "no daily selection controls")
    need("id: presentation" in qml and "id: pageHeading" in qml, "compact presentation toolbar")
    need("#2E9BD6" in qml and "#1A6FA0" in qml, "Sable palette")
    sonar = (ROOT / "sonar-project.properties").read_text()
    need("sonar.organization=sableos-project\n" in sonar and "sonar.projectKey=sableos-project_sablehealth\n" in sonar, "Sonar identity")
    print("PASS_SH_N1_STATIC_CONTRACT (not native build or physical acceptance)")


if __name__ == "__main__":
    main()
