#!/usr/bin/env python3
"""Collects what Android's kernel says about the Titan 2's rear screen.

  python3 rear-screen.py ~/titan2-backup rear-screen.tar.gz

Reads only vendor_boot_a.img and dtbo_a.img of the backup: the drivers of the
two screens and their touch layers, and the board's device trees. Nothing in
there is personal: they are the same on every Titan 2.
"""
import io
import re
import struct
import sys
import tarfile
import zlib
from pathlib import Path

WANTED = re.compile(r"panel|lcm|lcd|hynitron|cst\d|touch|tpd|backlight|bl_|_bl|leds|aw99|gate-?ic|bias|modules\.", re.I)


def lz4_legacy(data, at):
    """The unpacked frame that starts at `at`, and where it ends."""
    out, at = bytearray(), at + 4
    while at + 4 <= len(data):
        size = struct.unpack_from("<I", data, at)[0]
        if not 0 < size <= 0x1000000 or at + 4 + size > len(data):
            break
        at += 4
        block, end = bytearray(), at + size
        while at < end:
            token = data[at]
            at += 1
            count = token >> 4
            if count == 15:
                while data[at] == 255:
                    count, at = count + 255, at + 1
                count, at = count + data[at], at + 1
            block += data[at:at + count]
            at += count
            if at >= end:
                break
            back = data[at] | data[at + 1] << 8
            at, count = at + 2, token & 15
            if count == 15:
                while data[at] == 255:
                    count, at = count + 255, at + 1
                count, at = count + data[at], at + 1
            count += 4
            start = len(block) - back
            if back >= count:
                block += block[start:start + count]
            else:
                piece = bytes(block[start:])
                block += (piece * (count // back + 1))[:count]
        out += block
    return bytes(out), at


def unpacked(ramdisk):
    at = 0
    while at < len(ramdisk):
        if ramdisk[at:at + 4] == b"\x02\x21\x4c\x18":
            data, at = lz4_legacy(ramdisk, at)
            yield data
        elif ramdisk[at:at + 2] == b"\x1f\x8b":
            part = zlib.decompressobj(31)
            yield part.decompress(ramdisk[at:])
            at = len(ramdisk) - len(part.unused_data)
        elif ramdisk[at:at + 6] == b"070701":
            yield ramdisk[at:]
            return
        else:
            at += 1


def cpio(data):
    at = data.find(b"070701")
    while at >= 0 and data[at:at + 6] == b"070701":
        field = [int(data[at + 6 + 8 * i:at + 14 + 8 * i], 16) for i in range(13)]
        size, name_size = field[6], field[11]
        name = data[at + 110:at + 109 + name_size].decode(errors="replace")
        body = (at + 110 + name_size + 3) & ~3
        yield name, data[body:body + size]
        at = data.find(b"070701", (body + size + 3) & ~3)


def main():
    backup, target = Path(sys.argv[1]).expanduser(), sys.argv[2]
    image = (backup / "vendor_boot_a.img").read_bytes()
    if image[:8] != b"VNDRBOOT":
        sys.exit("vendor_boot_a.img is not what it should be.")
    page, _, _, ramdisk_size = struct.unpack_from("<4I", image, 12)
    header_size, dtb_size = struct.unpack_from("<2I", image, 28 + 2048 + 4 + 16)

    def pages(size):
        return (size + page - 1) // page * page

    ramdisk_at = pages(header_size)
    dtb_at = ramdisk_at + pages(ramdisk_size)
    names, count = [], 0
    with tarfile.open(target, "w:gz") as tar:
        def add(name, data):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))

        add("vendor_boot.dtb", image[dtb_at:dtb_at + dtb_size])
        add("dtbo.img", (backup / "dtbo_a.img").read_bytes().rstrip(b"\0"))
        for data in unpacked(image[ramdisk_at:ramdisk_at + ramdisk_size]):
            for name, body in cpio(data):
                names.append(f"{len(body)} {name}")
                base = name.rsplit("/", 1)[-1]
                if "modules" in name and body and WANTED.search(base):
                    add(f"modules/{base}", body)
                    count += 1
        add("names.txt", "\n".join(names).encode())
    print(f"{target}: {count} drivers, {len(names)} names")


main()
