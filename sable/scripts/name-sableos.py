#!/usr/bin/env python3
"""Names SableOS where Marathon's screens name Marathon.

    name-sableos.py TREE

Rewrites the text a person reads, and nothing else, in a source tree that is
about to be built: `qsTr()` in the QML and JavaScript of the shell and the
apps, and the English of the shell's Fluent file. Done to the build's copy
rather than here, a merge from Marathon meets no changed line.
"""

import re
import sys
from pathlib import Path

TRANSLATED = re.compile(r'(qsTr\(\s*")((?:[^"\\]|\\.)*)(")')
# Where the text is about Marathon itself.
KEPT = {"apps/settings/pages/AboutPage.qml", "apps/settings/pages/LicensesPage.qml"}


def named(text: str) -> str:
    return re.sub(r"\bMarathon(?: OS)?\b", "SableOS", text)


def screens(text: str) -> str:
    return TRANSLATED.sub(lambda m: m[1] + named(m[2]) + m[3], text)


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
