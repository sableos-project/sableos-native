"""Android's partitions, which share the partition "super" on the flash. Only read."""

import hashlib
import struct
import sys

SUPER = "/dev/disk/by-partlabel/super"
BLOCK = 4096
SECTOR = 512


def lists(disk):
    """Slot A's list of partitions and its spare copy, after two of the geometry."""
    disk.seek(BLOCK)
    magic, _, _, size, slots, _ = struct.unpack("<II32sIII", disk.read(52))
    if magic != 0x616C4467:
        sys.exit("this is not Android's super partition")
    for start in (3 * BLOCK, 3 * BLOCK + slots * size):
        disk.seek(start)
        yield disk.read(size)


def partitions(disk):
    """{name: [(offset, length)]} of Android's logical partitions, slot A."""
    for data in lists(disk):
        header = struct.unpack_from("<I", data, 8)[0]
        if data[:4] != b"0PLA" or header > len(data):
            continue
        # The checksum counts itself as zeros.
        if hashlib.sha256(data[:12] + bytes(32) + data[44:header]).digest() == data[12:44]:
            break
    else:
        sys.exit("super has no list of partitions")
    # Offset, number and size of the entries: of partitions, then of extents.
    parts = struct.unpack_from("<III", data, 80)
    pieces = struct.unpack_from("<III", data, 92)
    extents = [
        struct.unpack_from("<QIQI", data, header + pieces[0] + n * pieces[2]) for n in range(pieces[1])
    ]
    found = {}
    for n in range(parts[1]):
        name, _, first, count, _ = struct.unpack_from("<36sIIII", data, header + parts[0] + n * parts[2])
        found[name.rstrip(b"\0").decode()] = [
            (start * SECTOR, sectors * SECTOR)
            for sectors, kind, start, _ in extents[first : first + count]
            if kind == 0
        ]
    return found
