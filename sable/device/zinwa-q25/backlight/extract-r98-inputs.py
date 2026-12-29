#!/usr/bin/env python3
"""Extract only the checksum-pinned r98 kernel recipe inputs from its Git archive."""
import hashlib
import json
from pathlib import Path
import sys
import tarfile

manifest = json.loads(Path(sys.argv[1]).read_text())
archive = Path(sys.argv[2])
out = Path(sys.argv[3])
out.mkdir(parents=True, exist_ok=True)
entries = [manifest["config"], *manifest["patches"]]
prefix = f"Marathon-Shell-{manifest['upstream_commit']}/packaging/packages/linux-zinwa-q25/"
with tarfile.open(archive, "r:gz") as src:
    for entry in entries:
        name = entry["name"]
        if Path(name).name != name:
            raise SystemExit("STOP: invalid input name")
        member = src.getmember(prefix + name)
        if not member.isfile() or member.size > 32 * 1024 * 1024:
            raise SystemExit(f"STOP: unsafe archive member {name}")
        stream = src.extractfile(member)
        if stream is None:
            raise SystemExit(f"STOP: missing {name}")
        data = stream.read()
        if hashlib.sha512(data).hexdigest() != entry["sha512"]:
            raise SystemExit(f"STOP: checksum mismatch: {name}")
        (out / name).write_bytes(data)
(out / "series").write_text("".join(e["name"] + "\n" for e in manifest["patches"]))
print(f"PASS: {len(entries)} exact r98 recipe inputs, patch order preserved")
