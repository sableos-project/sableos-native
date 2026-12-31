#!/usr/bin/env python3
"""Runs in the container of stock-wifi-calling.sh, on the stock vendor
partition's files: the numbers of the fields in the modem's messages for
Wi-Fi calling, by the names of the functions that write and read them.

    stock-messages.py <folder with the files>
"""

import pathlib
import re
import subprocess
import sys

WANTED = re.compile(r"(?i)wfc|epdg|iwlan|wifi")
FIELD = range(0x100, 0x140)


def functions(file):
    """{name: (address, size)} of what the library offers and names."""
    out = subprocess.run(["readelf", "-Ws", str(file)], capture_output=True, text=True, errors="replace").stdout
    found = {}
    for line in out.splitlines():
        part = line.split()
        if len(part) >= 8 and part[3] == "FUNC" and part[6] != "UND" and "mipc" in part[7].lower() and WANTED.search(part[7]):
            size = int(part[2], 0)
            found[part[7].split("@")[0]] = (int(part[1], 16), size)
    return found


def sections(file):
    """[(address, offset, size)] of the parts that are loaded."""
    out = subprocess.run(["readelf", "-Wl", str(file)], capture_output=True, text=True, errors="replace").stdout
    parts = [line.split() for line in out.splitlines() if line.strip().startswith("LOAD")]
    return [(int(p[2], 16), int(p[1], 16), int(p[4], 16)) for p in parts]


def numbers(data, start, size):
    """The constants a function loads that may be a field or a message."""
    found = []
    for at in range(start, min(start + size, len(data) - 3), 4):
        word = int.from_bytes(data[at : at + 4], "little")
        if word & 0x7FE00000 == 0x52800000:  # movz, 32 or 64 bits
            value = word >> 5 & 0xFFFF
            if (value & 0x7FFF in FIELD or value & 0x3F00 == 0x0B00) and value not in found:
                found.append(value)
    return found


def main():
    for file in sorted(pathlib.Path(sys.argv[1]).rglob("*.so")):
        if "lib64" not in file.parts or b"mipc" not in (data := file.read_bytes()) or not WANTED.search(data.decode("latin-1")):
            continue
        parts = sections(file)
        if not (found := functions(file)):
            continue
        print("==", file.relative_to(sys.argv[1]))
        for name, (address, size) in sorted(found.items()):
            offset = next((o + address - a for a, o, s in parts if a <= address < a + s), None)
            values = numbers(data, offset, min(size, 400)) if offset is not None else []
            print(f"{name[:110]}  {size}  {' '.join(f'{v:04x}' for v in values)}")


if __name__ == "__main__":
    main()
