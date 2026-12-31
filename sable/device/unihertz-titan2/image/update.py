#!/usr/bin/env python3
"""Runs on the phone as root, sent by "titan2.sh update": the system of a new
image in place of the running one. Setup, accounts, files and settings stay.

    update.py <sableos.img

It copies the new /usr and /boot beside the old ones and swaps them only when
they are complete, so a cable pulled out changes nothing. The old ones stay as
/usr.old and /boot.old until the next update.
"""

import ctypes
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

WORK = Path("/var/lib/sable-titan2")
IMAGE = WORK / "new.ext4"
MOUNT = Path("/run/sable-titan2-new")
# What of /etc is SableOS's and not the person's. Of the rest, what the phone changed stays.
OURS = ("greetd", "marathon", "wireplumber")
# /etc as the last update brought it, to tell what was changed on the phone.
SHIPPED = WORK / "etc"
# Users and names the phone keeps, changed or not: their files belong together.
THE_PHONES = ("passwd", "group", "shadow", "gshadow", "subuid", "subgid", "machine-id", "hostname")
HEADER = 28
CHUNK = 12


def exactly(stream, length):
    data = stream.read(length)
    if len(data) != length:
        sys.exit("The image did not arrive whole. Nothing was changed; run this again.")
    return data


def unpack(stream, target):
    """Android's sparse image format, as fastboot takes it."""
    magic, _, _, header, chunk_header, block, blocks, chunks, _ = struct.unpack("<IHHHHIIII", exactly(stream, HEADER))
    if (magic, header, chunk_header) != (0xED26FF3A, HEADER, CHUNK):
        sys.exit("This is not an image from titan2.sh.")
    shown = -1
    with target.open("wb") as out:
        for _ in range(chunks):
            kind, _, count, total = struct.unpack("<HHII", exactly(stream, CHUNK))
            size = count * block
            if kind == 0xCAC1:
                while size:
                    data = exactly(stream, min(size, 1 << 22))
                    out.write(data)
                    size -= len(data)
                    done = 100 * out.tell() // (blocks * block)
                    if done != shown:
                        print(f"\r   {done} %", end="", flush=True)
                        shown = done
            elif kind == 0xCAC2:
                fill = exactly(stream, 4)
                if any(fill):
                    out.write(fill * (size // 4))
                else:
                    out.seek(size, os.SEEK_CUR)
            elif kind == 0xCAC3:
                out.seek(size, os.SEEK_CUR)
            else:
                exactly(stream, total - CHUNK)
        out.truncate(blocks * block)
    print("\r   100 %")


def swap(new, old):
    """Exchanges two folders in one step."""
    at_cwd, exchange = -100, 2
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renameat2(at_cwd, os.fsencode(new), at_cwd, os.fsencode(old), exchange):
        sys.exit(f"{old} could not be swapped: {os.strerror(ctypes.get_errno())}")


def copy(source, target):
    subprocess.run(["cp", "-a", source, target], check=True)


def same(one, other):
    if one.is_symlink() or other.is_symlink():
        return one.is_symlink() and other.is_symlink() and os.readlink(one) == os.readlink(other)
    return one.is_file() and other.is_file() and one.read_bytes() == other.read_bytes()


def update_etc(new):
    """New files, SableOS's own, and those nobody changed since the last update."""
    for path in sorted(new.rglob("*")):
        name = path.relative_to(new)
        target = Path("/etc") / name
        if path.is_dir() and not path.is_symlink():
            if not os.path.lexists(target):
                copy(path, target)
        elif (
            name.parts[0] in OURS
            or not os.path.lexists(target)
            or (name.name not in THE_PHONES and same(target, SHIPPED / name))
        ):
            if target.is_dir() and not target.is_symlink():
                continue
            part = target.with_name(f"{target.name}.sable-new")
            copy(path, part)
            part.replace(target)
    # Beside the old one first: half a copy would lose what it is for.
    shipped = SHIPPED.with_name("etc.new")
    shutil.rmtree(shipped, ignore_errors=True)
    copy(new, shipped)
    shutil.rmtree(SHIPPED, ignore_errors=True)
    shipped.rename(SHIPPED)


def update_android():
    """Android starts from its settings in /var, which only a first start copies."""
    settings = Path("/var/lib/deckard/deckard.cfg")
    if settings.exists():
        copy("/usr/share/marathon/deckard.cfg", settings)


def main():
    if Path("/proc/device-tree/compatible").read_bytes().split(b"\0")[0] != b"unihertz,titan2":
        sys.exit("This phone is not a Titan 2 with SableOS.")
    WORK.mkdir(parents=True, exist_ok=True)
    for old in ("/usr.old", "/usr.new", "/boot.old", "/boot.new"):
        shutil.rmtree(old, ignore_errors=True)
    if shutil.disk_usage(WORK).free < 16 << 30:
        sys.exit("The update needs 16 GB free on the phone. Nothing was changed.")
    MOUNT.mkdir(exist_ok=True)
    try:
        print("== Copying the new system to the phone", flush=True)
        unpack(sys.stdin.buffer, IMAGE)
        subprocess.run(["mount", "-o", "loop,ro", IMAGE, MOUNT], check=True)
        try:
            release = (MOUNT / "usr/lib/os-release").read_text()
            if "IMAGE_ID=unihertz-titan2" not in release:
                sys.exit("This image is not for the Titan 2. Nothing was changed.")
            print("== Putting it beside the old one", flush=True)
            copy(MOUNT / "usr", "/usr.new")
            # systemd adds new system users when /usr is newer than /etc.
            os.utime("/usr.new")
            copy(MOUNT / "boot", "/boot.new")
            os.sync()
            print("== Changing over", flush=True)
            update_etc(MOUNT / "etc")
            fonts = Path("var/cache/fontconfig")
            shutil.copytree(MOUNT / fonts, "/" / fonts, dirs_exist_ok=True)
            swap("/usr.new", "/usr")
            swap("/boot.new", "/boot")
            update_android()
            os.rename("/usr.new", "/usr.old")
            os.rename("/boot.new", "/boot.old")
            os.sync()
        finally:
            subprocess.run(["umount", MOUNT], check=False)
    finally:
        IMAGE.unlink(missing_ok=True)
        os.sync()
    print("== Done. The phone restarts: choose Linux partition, then SableOS, in its menu.", flush=True)
    # A timer may be up to a minute late unless told otherwise. titan2.sh sees
    # to it that the phone does go.
    timer = ["systemd-run", "--quiet", "--on-active=2", "--timer-property=AccuracySec=100ms"]
    subprocess.run([*timer, "systemctl", "reboot"], check=False)


if __name__ == "__main__":
    main()
