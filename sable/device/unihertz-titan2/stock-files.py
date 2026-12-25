#!/usr/bin/env python3
"""Finds the stock firmware that a connected Titan 2 runs, and copies the files
that TWRP is made from.

    stock-files.py <folder with firmware> <new folder>

The phone's bootloader keeps a checksum over the firmware's signed tables
(ro.boot.vbmeta.digest). This works out the same for every firmware in the
folder, in zips too, and takes only one that gives the phone's. The phone is
only read, over adb, with Android running.
"""
import hashlib
import re
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

WANTED = ("vbmeta.img", "vendor_boot.img", "init_boot.img", "boot.img", "dtbo.img")


class Firmware:
    """The images of one folder, or of one folder in a zip."""

    def __init__(self, name, files, read):
        self.name, self.files, self.read = name, files, read

    def image(self, partition):
        for name in (f"{partition}.img", f"{partition}_a.img"):
            if name in self.files:
                return self.read(self.files[name])
        return None


def firmwares(root):
    for vbmeta in sorted(root.rglob("vbmeta*.img")):
        if vbmeta.name in ("vbmeta.img", "vbmeta_a.img"):
            files = {f.name: f for f in vbmeta.parent.glob("*.img")}
            yield Firmware(str(vbmeta.parent), files, Path.read_bytes)
    for path in sorted(root.rglob("*.zip")):
        try:
            archive = zipfile.ZipFile(path)
        except (zipfile.BadZipFile, OSError) as error:
            print(f"  not read: {path}: {error}")
            continue
        folders = {}
        for name in archive.namelist():
            folder, _, file = name.rpartition("/")
            folders.setdefault(folder, {})[file] = name
        for folder, files in folders.items():
            if "vbmeta.img" in files or "vbmeta_a.img" in files:
                yield Firmware(f"{path}: {folder or '/'}", files, archive.read)


def table(image):
    """The signed table of an image: the whole of a vbmeta, or behind a footer."""
    if image[-64:-60] == b"AVBf":
        offset, size = struct.unpack(">QQ", image[-64 + 20 : -64 + 36])
        image = image[offset : offset + size]
    if image[:4] != b"AVB0":
        raise ValueError("has no signed table")
    auth, aux = struct.unpack_from(">QQ", image, 12)
    return image[: 256 + auth + aux]


def chained(blob):
    """The partitions whose own tables count too, in order."""
    (auth,) = struct.unpack_from(">Q", blob, 12)
    start, size = struct.unpack_from(">QQ", blob, 96)
    at = 256 + auth + start
    end = at + size
    while at < end:
        tag, following = struct.unpack_from(">QQ", blob, at)
        if tag == 4:
            (length,) = struct.unpack_from(">I", blob, at + 20)
            yield blob[at + 92 : at + 92 + length].decode()
        at += 16 + following


def digest(firmware):
    main = table(firmware.image("vbmeta"))
    total = hashlib.sha256(main)
    for partition in chained(main):
        image = firmware.image(partition)
        if image is None:
            raise ValueError(f"has no {partition}.img")
        total.update(table(image))
    return total.hexdigest()


def prop(name):
    return subprocess.run(
        ["adb", "shell", "getprop", name], check=True, capture_output=True, text=True
    ).stdout.strip()


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    root, to = Path(sys.argv[1]).expanduser(), Path(sys.argv[2]).expanduser()
    if to.exists():
        sys.exit(f"{to} is there already: give a new folder")
    want = prop("ro.boot.vbmeta.digest").lower()
    print("phone:", prop("ro.vendor.build.fingerprint"))
    print("      ", want or "gives no checksum")
    if not re.fullmatch("[0-9a-f]{64}", want):
        sys.exit("The phone does not say which firmware it has. Nothing was copied.")
    found = None
    for firmware in firmwares(root):
        try:
            has = digest(firmware)
        except (ValueError, struct.error, NotImplementedError, RuntimeError) as error:
            has = str(error)
        print(f"{'MATCH' if has == want else 'other'}: {firmware.name}\n       {has}")
        if has == want and found is None and firmware.image("vendor_boot"):
            found = firmware
    if found is None:
        sys.exit("No firmware in there is the phone's. Nothing was copied.")
    to.mkdir(parents=True)
    for name in WANTED:
        image = found.image(name.removesuffix(".img"))
        if image is not None:
            (to / name).write_bytes(image)
    print(f"Copied from {found.name} to {to}:", *sorted(f.name for f in to.iterdir()))


main()
