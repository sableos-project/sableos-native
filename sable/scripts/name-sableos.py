#!/usr/bin/env python3
"""Names SableOS where Marathon's screens name Marathon, and Pilot Cosgrove.

    name-sableos.py TREE

Rewrites the text a person reads, and nothing else, in a source tree that is
about to be built: `qsTr()` in the QML and JavaScript of the shell and the
apps, the English of the shell's Fluent file, and what Pilot and its service
call it. Done to the build's copy rather than here, a merge from Marathon
meets no changed line.
"""

import re
import sys
from pathlib import Path

# One text, or several joined with +.
TRANSLATED = re.compile(r'qsTr\(\s*"(?:[^"\\]|\\.)*"(?:\s*\+\s*"(?:[^"\\]|\\.)*")*')
# Rust's texts, and what could be taken for the start of one.
RUST = re.compile(r"""//[^\n]*|r#".*?"#|'(?:\\.|[^\\'\n])'|"(?:\\.|[^"\\])*\"""", re.S)
# Where the text is about Marathon itself.
KEPT = {"apps/settings/pages/AboutPage.qml", "apps/settings/pages/LicensesPage.qml"}


def named(text: str) -> str:
    text = re.sub(r"\bMarathon(?: OS)?\b", "SableOS", text)
    # Not in a name such as org.shipwright.Pilot, or in its path.
    return re.sub(r"(?<![./\w-])Pilot\b(?![.]\w)", "Cosgrove", text)


def screens(text: str) -> str:
    return TRANSLATED.sub(lambda m: named(m[0]), text)


def service(text: str) -> str:
    """What Pilot's service says. What it asks its model to judge by stays as
    it was measured with, and so does the name its notifications go by."""
    code, tests, rest = text.partition("\n#[cfg(test)]\n")

    def one(m: re.Match) -> str:
        said = m[0]
        line = code[code.rfind("\n", 0, m.start()) + 1 : m.start()]
        if said in ('"hey pilot, "', '"pilot, "'):
            return f'{said}, {said.replace("pilot", "cosgrove")}'
        judged = "criteria" in line or said.startswith('"Stop, cancel or undo')
        if said[0] != '"' or judged or said == '"Pilot"':
            return said
        return named(said)

    return RUST.sub(one, code) + tests + rest


def desktop(text: str) -> str:
    return re.sub(r"^Name=Pilot$", "Name=Cosgrove", text, flags=re.M)


def fluent(text: str) -> str:
    lines = []
    for line in text.splitlines(keepends=True):
        key, equals, value = line.partition("=")
        if line.startswith("#") or not equals:
            lines.append(line if line.startswith("#") else named(line))
        else:
            lines.append(key + equals + named(value))
    return "".join(lines)


def main(tree: Path) -> int:
    changed = 0
    files = [(p, screens) for d in ("shell/qml", "apps", "marathon-silica") for s in ("*.qml", "*.js") for p in (tree / d).rglob(s)]
    files += [(p, fluent) for p in (tree / "crates").glob("*/i18n/en/*.ftl")]
    files += [(p, service) for p in (tree / "crates/pilotd/src").rglob("*.rs")]
    files.append((tree / "apps/pilot/manifest.json", named))
    files.append((tree / "apps/pilot/shoal-pilot.desktop", desktop))
    for path, rewrite in files:
        name = path.relative_to(tree).as_posix()
        if name in KEPT or "/tests/" in name or path.is_symlink():
            continue
        before = path.read_text(encoding="utf-8")
        after = rewrite(before)
        if after != before:
            path.write_text(after, encoding="utf-8")
            changed += 1
    print(f"== SableOS named in {changed} files")
    return 0 if changed else 1


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(main(Path(sys.argv[1])))
