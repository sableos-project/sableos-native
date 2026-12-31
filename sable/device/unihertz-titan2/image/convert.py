#!/usr/bin/env python3
"""Makes the Titan 2's image out of the Q25's SableOS image.

The two phones share everything above the kernel. This takes out what the
Q25's own packages put in, and adds the Titan 2's kernel, drivers' firmware,
Mesa and settings. It runs in the container of image/Containerfile, from
titan2.sh, and needs no root: debugfs edits the image file.

  convert.py Q25.ext4.zst BUILD_DIR OUT.img --version V [--phone DIR] [--ssh-key FILE]

BUILD_DIR holds Image.gz, initramfs, dtbs/, modules/lib/modules/<release>, the
camera library in usr/, what the modem needs in modem/usr/, the services for the
fingerprint sensor in fingerprint/usr/, Android's lists of carriers in apns/ and
the drivers of Android's /vendor in android/.
--phone is a folder with one phone's own files, which titan2.sh takes from its
backup: firmware/, and the modem's in modem/. An image made with them is for
that phone alone.
"""

import argparse
import hashlib
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ARM64 = Path("/arm64")

# The Q25's own packages, by their names in apk's database.
Q25 = {
    "linux-zinwa-q25",
    "q25-kernel-modules",
    "q25-connsys-firmware",
    "q25-gnss-firmware",
    "q25-modem",
    "q25-gpu-render",
    "mt6789-platform",
    "device-zinwa-q25",
    "device-zinwa-q25-marathon",
}
# What of them is not about the Q25 at all.
KEEP = re.compile(
    r"""etc/systemd/system/systemd-.*          # masks: repart above all, which would write a partition table
      | etc/UPower/UPower\.conf\.d/.*
      | usr/lib/sysctl\.d/60-q25-.*
      | usr/lib/systemd/logind\.conf\.d/.*
      | usr/lib/systemd/system-preset/05-q25\.preset
      | usr/lib/systemd/system/(.*\.wants/)?q25-(firewall|zram-swap)\.service
      | usr/lib/systemd/system/(.*\.wants/)?unudhcpd@.*
      | usr/lib/NetworkManager/conf\.d/90-q25-usb-recovery\.conf
      | usr/lib/modules-load\.d/q25-deckard\.conf
      | usr/lib/udev/rules\.d/90-q25-recovery-console\.rules
      | usr/lib/tmpfiles\.d/marathon-deckard\.conf
      | usr/share/polkit-1/rules\.d/50-marathon-deckard\.rules
      | usr/share/marathon/(deckard\.cfg|q25-firewall\.nft)
      | usr/share/fonts/.*""",
    re.VERBOSE,
)
# SableOS's own additions for the Q25's screen (zinwa-q25/image/make-image.sh).
Q25_FILES = [
    "usr/libexec/marathon/sable-q25-backlight",
    "usr/lib/systemd/system/sable-q25-backlight.service",
    "usr/lib/systemd/system/sysinit.target.wants/sable-q25-backlight.service",
    "usr/lib/systemd/system/systemd-backlight@backlight:14013000.dsi.0.service",
    "usr/lib/systemd/system/q25-root-arm.service.d/50-sable.conf",
    # Marathon's own updates, for a disk laid out as the Q25's.
    "usr/lib/sysupdate.d/marathon-10-q25-root.transfer",
    "usr/share/marathon/carrier.conf",
]
OLD_TREES = ["boot", "usr/lib/modules", "usr/lib/q25", "usr/share/kernel"]
# The start entries: label, title, board, further kernel arguments.
ROOT = "t2.root=part:linux mtk_ccci.power_ctrl=1 mtk_ccci.runtime_data=1 mtk_ccci.wwan_ports=1 mtk_ccci.data=1"
# As on the Q25: without "splash" Plymouth shows the kernel's log, in colours.
SPLASH = "quiet loglevel=3 systemd.show_status=false vt.global_cursor_default=0 splash"
ENTRIES = [
    ("sableos", "SableOS", "sable", f"{ROOT} {SPLASH}"),
    ("sableos-log", "SableOS, showing its log", "sable", f"{ROOT} loglevel=7 systemd.show_status=true"),
    ("sableos-safe", "SableOS, simple screen", "sable-fb", f"{ROOT} loglevel=7 sable.gpu=off"),
    ("rescue", "Rescue (SSH over USB only)", "", "loglevel=7"),
]
# The last one is for the phone's secure system, which the fingerprint sensor is behind: it lists
# its services only to a caller that says it speaks the same version.
COMMON = "console=tty0 systemd.gpt_auto=0 systemd.confext=0 systemd.sysext=0 ffa_module.redeclare_version=1"


def die(message):
    sys.exit(f"convert: {message}")


class Image:
    """An ext4 file system in a file, read and written with debugfs."""

    def __init__(self, path, tmp):
        self.path = path
        self.tmp = tmp
        self.jobs = []
        self.added = {}
        self.links = {}
        self.dirs = set()

    def debugfs(self, *commands, write=False):
        script = self.tmp / "commands"
        script.write_text("".join(f"{c}\n" for c in commands))
        return subprocess.run(
            ["debugfs", *(["-w"] if write else []), "-f", str(script), str(self.path)],
            env={**os.environ, "DEBUGFS_PAGER": "cat", "LC_ALL": "C"},
            capture_output=True,
            text=True,
            errors="replace",
            check=True,
        ).stdout

    def read(self, path):
        out = self.tmp / "read"
        out.unlink(missing_ok=True)
        self.debugfs(f'dump "/{path}" "{out}"')
        return out.read_bytes() if out.exists() else None

    def list(self, *paths):
        """The entries of folders: {path: mode}, without . and .. ."""
        found = {}
        paths = list(paths)
        output = self.debugfs(*(f'ls -p "/{p}"' for p in paths))
        # Each command is echoed before its output.
        for block in re.split(r"^debugfs: ", output, flags=re.M)[1:]:
            command, _, listing = block.partition("\n")
            folder = command.split('"')[1].strip("/")
            for line in listing.splitlines():
                parts = line.split("/")
                if len(parts) >= 7 and parts[1].isdigit() and parts[5] not in (".", ".."):
                    found[f"{folder}/{parts[5]}".strip("/")] = int(parts[2], 8)
        return found

    def walk(self, top):
        """Every path under a folder, folders before what is in them."""
        found, level = {}, [top]
        while level:
            entries = self.list(*level)
            found.update(entries)
            level = [p for p, mode in entries.items() if stat.S_ISDIR(mode)]
        return found

    def remove(self, paths):
        self.debugfs(*(f'rm "/{p}"' for p in paths), write=True)

    def remove_tree(self, top):
        found = self.walk(top)
        files = [p for p, mode in found.items() if not stat.S_ISDIR(mode)]
        folders = [p for p, mode in found.items() if stat.S_ISDIR(mode)]
        self.remove(files)
        self.debugfs(*(f'rmdir "/{p}"' for p in reversed(folders)), write=True)

    def add(self, source, path, mode=None):
        """Adds a file, link or whole folder; done by write()."""
        source = Path(source)
        path = path.strip("/")
        if source.is_symlink():
            self.links[path] = os.readlink(source)
        elif source.is_dir():
            self.dirs.add(path)
            for child in sorted(source.iterdir()):
                self.add(child, f"{path}/{child.name}", mode)
            return
        else:
            executable = source.stat().st_mode & 0o111
            self.added[path] = (source, mode or (0o755 if executable else 0o644))
        for parent in Path(path).parents:
            if str(parent) != ".":
                self.dirs.add(str(parent))

    def text(self, path, text, mode=0o644):
        source = self.tmp / "text" / path
        source.parent.mkdir(parents=True, exist_ok=True)
        source.write_text(text)
        self.add(source, path, mode)

    def write(self):
        there = {}
        for folder in sorted(self.dirs, key=lambda d: d.count("/")):
            there[folder] = self.list(folder)
        # A link such as /lib would be followed in one place and not in another.
        for folder in self.dirs:
            parent = str(Path(folder).parent)
            entries = there.get(parent) if parent != "." else self.list("")
            mode = (entries or {}).get(folder)
            if mode is not None and not stat.S_ISDIR(mode):
                die(f"/{folder} is not a folder in the image")
        commands = []
        for folder in sorted(self.dirs, key=lambda d: (d.count("/"), d)):
            parent = str(Path(folder).parent)
            known = self.list("") if parent == "." else there.get(parent, {})
            if folder not in known:
                commands += [f'mkdir "/{folder}"', f'set_inode_field "/{folder}" mode 040755']
        for path in [*self.added, *self.links]:
            if path in there.get(str(Path(path).parent), {}):
                commands.append(f'rm "/{path}"')
        for path, (source, mode) in self.added.items():
            commands += [
                f'write "{source}" "/{path}"',
                f'set_inode_field "/{path}" uid 0',
                f'set_inode_field "/{path}" gid 0',
                f'set_inode_field "/{path}" mode 0100{mode:o}',
            ]
        commands += [f'symlink "/{path}" "{target}"' for path, target in self.links.items()]
        self.debugfs(*commands, write=True)

    def verify(self):
        """Reads everything back: debugfs reports no failures by itself."""
        back = self.tmp / "back"
        back.mkdir()
        names = {path: str(back / str(n)) for n, path in enumerate(self.added)}
        self.debugfs(*(f'dump "/{path}" "{out}"' for path, out in names.items()))
        folders = {str(Path(p).parent) for p in [*self.added, *self.links]}
        modes = self.list(*sorted(folders))
        for path, (source, mode) in self.added.items():
            out = Path(names[path])
            if not out.exists() or digest(out) != digest(source):
                die(f"/{path} did not go into the image")
            if modes.get(path) != stat.S_IFREG | mode:
                die(f"/{path} has mode {modes.get(path, 0):o}")
        for path in self.links:
            if not stat.S_ISLNK(modes.get(path, 0)):
                die(f"/{path} did not go into the image")
        shutil.rmtree(back)


def digest(path):
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def packages(text):
    """apk's database: [(name, record, [files])]."""
    found = []
    for record in text.strip().split("\n\n"):
        name, folder, files = "", "", []
        for line in record.splitlines():
            key, value = line[:2], line[2:]
            if key == "P:":
                name = value
            elif key == "F:":
                folder = value
            elif key == "R:":
                files.append(f"{folder}/{value}".strip("/"))
        found.append((name, record, files))
    return found


def usr(path):
    """Alpine's /lib and /bin are links into /usr in the image."""
    path = re.sub(r"^(lib|bin|sbin)/", r"usr/\1/", path)
    return re.sub(r"^usr/sbin/", "usr/bin/", path)


def take_out_the_q25(image):
    database = image.read("usr/lib/apk/db/installed")
    if not database:
        die("the image has no list of packages")
    records = packages(database.decode())
    names = {name for name, _, _ in records}
    if missing := Q25 - names:
        die(f"this is not a Q25 image: it has no {', '.join(sorted(missing))}")
    replaced = {name for name in names if re.fullmatch(r"mesa(-.*)?", name) and name != "mesa-utils"}
    gone, staying = set(), set()
    for name, _, files in records:
        for path in map(usr, files):
            if name in replaced or (name in Q25 and not KEEP.fullmatch(path)):
                gone.add(path)
            else:
                staying.add(path)
    image.remove(sorted((gone - staying) | set(Q25_FILES)))
    for tree in OLD_TREES:
        image.remove_tree(tree)
    left = [record for name, record, _ in records if name not in Q25 | replaced]
    image.text("usr/lib/apk/db/installed", "\n\n".join(left) + "\n\n")
    return replaced


def add_mesa(image, replaced):
    """The new Mesa's packages for the ones taken out, and the GPU's firmware."""
    database = (ARM64 / "usr/lib/apk/db/installed")
    if not database.exists():
        database = ARM64 / "lib/apk/db/installed"
    records = {name: (record, files) for name, record, files in packages(database.read_text())}
    version = re.search(r"^V:(\d+)\.(\d+)", records["mesa"][0], re.M)
    if (int(version[1]), int(version[2])) < (26, 3):
        die(f"Mesa {version[0][2:]} does not know the Mali-G615; it takes 26.3")
    if missing := replaced - set(records):
        die(f"the container has no {', '.join(sorted(missing))}")
    added = []
    for name in sorted(replaced):
        for path in records[name][1]:
            image.add(ARM64 / path, usr(path))
            added.append(ARM64 / path)
    firmware = "arm/mali/arch11.8/mali_csffw.bin"
    packed = next(ARM64.glob(f"**/firmware/{firmware}*"))
    unpacked = image.tmp / "mali_csffw.bin"
    if packed.suffix == ".zst":
        subprocess.run(["zstd", "-q", "-d", "-f", packed, "-o", unpacked], check=True)
    else:
        shutil.copyfile(packed, unpacked)
    image.add(unpacked, f"usr/lib/firmware/{firmware}", 0o644)
    return added


def check_libraries(image, added):
    """What the new libraries link to is in the image, or came with them."""
    there = {Path(p).name for p in image.list("usr/lib")} | {p.name for p in added}
    for path in added:
        if path.is_symlink() or not path.is_file() or path.read_bytes()[:4] != b"\x7fELF":
            continue
        needed = subprocess.run(["readelf", "-d", path], capture_output=True, text=True, check=True).stdout
        for library in re.findall(r"\(NEEDED\).*\[(.*)\]", needed):
            if library not in there and not library.startswith("libc.musl-"):
                die(f"{path.name} needs {library}, which the image does not have")


def add_kernel(image, build):
    releases = list((build / "modules/lib/modules").iterdir())
    if len(releases) != 1:
        die(f"{len(releases)} kernels in {build / 'modules'}")
    release = releases[0].name
    image.dirs.add(f"usr/lib/modules/{release}")
    for path in sorted(releases[0].iterdir()):
        # Links to the source it was built from.
        if path.name not in ("build", "source"):
            image.add(path, f"usr/lib/modules/{release}/{path.name}")
    image.add(build / "Image.gz", "boot/Image.gz", 0o644)
    image.add(build / "initramfs", "boot/initramfs", 0o644)
    config = [
        "# The entries of titan2-boot's \"Linux partition\" menu.",
        f"DEFAULT {ENTRIES[0][0]}",
    ]
    for label, title, board, arguments in ENTRIES:
        dtb = f"mt6878-unihertz-titan2{'-' if board else ''}{board}.dtb"
        image.add(build / "dtbs" / dtb, f"boot/dtbs/{dtb}", 0o644)
        config += [
            f"LABEL {label}",
            f"  MENU LABEL {title}",
            "  LINUX /boot/Image.gz",
            f"  FDT /boot/dtbs/{dtb}",
            "  INITRD /boot/initramfs",
            f"  APPEND {COMMON} {arguments}",
        ]
    image.text("boot/extlinux/extlinux.conf", "\n".join(config) + "\n")
    return release


def add_camera(image, build):
    """The camera library in place of Marathon's, whose version it has."""
    there = image.list("usr/lib")
    added = [path for path in sorted((build / "usr").rglob("*")) if path.is_symlink() or path.is_file()]
    for path in added:
        if path.name.startswith("libcamera") and f"usr/lib/{path.name}" not in there:
            die(f"the image has another libcamera than {path.name}")
        image.add(path, str(path.relative_to(build)))
    return added


def add_modem(image, build):
    """ModemManager with the plugin for this modem in place of Marathon's, whose
    plugins only fit the program that they were built with."""
    image.remove(image.list("usr/lib/ModemManager"))
    files = [path for path in sorted((build / "modem/usr").rglob("*")) if path.is_file()]
    for path in files:
        image.add(path, str(path.relative_to(build / "modem")))
    return files


def add_built(image, folder):
    """What was built for the image as it is in it, some of it in place of Marathon's."""
    files = [path for path in sorted((folder / "usr").rglob("*")) if path.is_file()]
    for path in files:
        image.add(path, str(path.relative_to(folder)))
    return files


def add_carriers(image, build):
    """The APN of each carrier, for the modem's service and the shell. Marathon's
    list knows no carriers on another's network, such as Google Fi."""
    path, own = "usr/share/mobile-broadband-provider-info/apns-conf.xml", "usr/share/marathon/apns-conf.xml"
    lists = [build / "apns/apns-full-conf.xml", build / "apns/carrier_list.textpb"]
    for name in (path, own):
        if (text := image.read(name)) is not None:
            lists.append(image.tmp / name.replace("/", "-"))
            lists[-1].write_bytes(text)
        elif name == path:
            die("the image has no list of APNs")
    made = subprocess.run([sys.executable, "-I", build / "apns/apns.py", *lists], capture_output=True, text=True)
    if made.returncode:
        die(made.stderr)
    image.text(path, made.stdout)


def add_android_mesa(image, build):
    """Deckard lays these over the /vendor of its Android at each start."""
    for path in sorted((build / "android").rglob("*.so")):
        image.add(path, f"usr/share/deckard/overlay/vendor/{path.relative_to(build / 'android')}", 0o644)


def add_android_screen(image):
    """Android's density for this panel: its apps get 480 units across. The size
    of its screen comes from the shell. The image has these settings twice, and
    Android starts from the copy in /var."""
    config = (image.read("usr/share/marathon/deckard.cfg") or b"").decode()
    config = re.sub(r"^(persist\.deckard\.(width|height) *=|# Android's display is).*\n", "", config, flags=re.M)
    config, changed = re.subn(r"^(ro\.sf\.lcd_density *= *)\d+$", r"\g<1>480", config, flags=re.M)
    if changed != 1:
        die("deckard.cfg is not as expected")
    for path in ("usr/share/marathon/deckard.cfg", "var/lib/deckard/deckard.cfg"):
        image.text(path, config)


def scale_splash(image):
    """The startup screen's double size is for upright panels in the image's
    script; this square one needs it as much (packaging's marathon.script)."""
    path = "usr/share/plymouth/themes/marathon/marathon.script"
    script = (image.read(path) or b"").decode()
    if "screen_height >= screen_width" in script:
        return
    script, changed = re.subn(r"\bscreen_height > screen_width\b", "screen_height >= screen_width", script)
    if changed != 1:
        die("the startup screen's script is not as expected")
    image.text(path, script)


def add_settings(image, version, ssh_key):
    image.add(HERE / "files/etc", "etc")
    image.add(HERE / "files/usr", "usr")
    os_release = image.read("usr/lib/os-release").decode()
    os_release, changed = re.subn(r'^IMAGE_ID="?zinwa-q25"?$', "IMAGE_ID=unihertz-titan2", os_release, flags=re.M)
    if changed != 1:
        die("os-release is not as expected")
    os_release = re.sub(r"^IMAGE_VERSION=.*$", f'IMAGE_VERSION="{version}"', os_release, flags=re.M)
    image.text("usr/lib/os-release", os_release)
    ucm = image.tmp / "tools/ucm/Titan2"
    for path in sorted(ucm.iterdir()):
        image.add(path, f"usr/share/alsa/ucm2/Titan2/{path.name}", 0o644)
    # By the name that the kernel gives the card's driver, in /proc/asound/cards.
    # Without it apps have no sound at all.
    image.links["usr/share/alsa/ucm2/conf.d/Titan2/Titan2.conf"] = "../../Titan2/Titan2.conf"
    image.dirs |= {"usr/share/alsa/ucm2/conf.d/Titan2"}
    image.add(image.tmp / "tools/sensors/90-titan2-sensors.rules", "usr/lib/udev/rules.d/90-titan2-sensors.rules", 0o644)
    image.add(image.tmp / "tools/mm-titan2/60-titan2-wwan.conf", "usr/lib/sysctl.d/70-titan2-wwan.conf", 0o644)
    image.add(image.tmp / "tools/netroot/t2-modem-nvcheck", "usr/libexec/sable/t2-modem-nvcheck", 0o755)
    # The start-up system has made the USB network already, under another name.
    image.links["etc/systemd/system/marathon-usb-gadget.service"] = "/dev/null"
    if ssh_key:
        image.text("etc/ssh/sable-builder-keys", ssh_key.read_text())
        image.text(
            "etc/ssh/sshd_config.d/10-sable-builder.conf",
            "# The computer that built this image: ssh root@172.16.42.1 over USB.\n"
            "Match User root\n"
            "\tPermitRootLogin prohibit-password\n"
            "\tAuthorizedKeysFile /etc/ssh/sable-builder-keys\n",
        )
        image.links["etc/systemd/system/multi-user.target.wants/sshd.service"] = "/usr/lib/systemd/system/sshd.service"
        image.dirs.add("etc/systemd/system/multi-user.target.wants")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("build", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--tools", type=Path, required=True, help="Serlk's titan2-tools")
    parser.add_argument("--phone", type=Path)
    parser.add_argument("--ssh-key", type=Path)
    args = parser.parse_args()

    raw = args.out.with_suffix(".ext4")
    print("== Unpacking the Q25's image", flush=True)
    subprocess.run(["zstd", "-q", "-d", "-f", "--sparse", args.source, "-o", raw], check=True)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / "tools").symlink_to(args.tools / "tools")
        image = Image(raw, tmp)
        print("== Taking out what is the Q25's", flush=True)
        replaced = take_out_the_q25(image)
        print("== Putting in the Titan 2's", flush=True)
        added = add_mesa(image, replaced)
        check_libraries(image, added + add_camera(image, args.build) + add_modem(image, args.build)
                        # The services for the fingerprint sensor.
                        + add_built(image, args.build / "fingerprint"))
        add_carriers(image, args.build)
        add_android_mesa(image, args.build)
        release = add_kernel(image, args.build)
        add_android_screen(image)
        scale_splash(image)
        add_settings(image, args.version, args.ssh_key)
        if args.phone:
            image.add(args.phone / "firmware", "usr/lib/firmware")
            # Its number and radio calibration: for the modem's service, not for apps.
            image.add(args.phone / "modem", "usr/lib/titan2-modem/ro", 0o600)
        image.write()
        print(f"== Reading back {len(image.added)} files", flush=True)
        image.verify()
    print("== Checking the file system", flush=True)
    check = subprocess.run(["e2fsck", "-fn", raw], capture_output=True, text=True)
    if check.returncode:
        die(f"the image is damaged:\n{check.stdout}")
    subprocess.run(["img2simg", raw, args.out], check=True)
    raw.unlink()
    print(f"Linux {release}, Mesa {next(p.name for p in added if p.name.startswith('libgallium'))}")


if __name__ == "__main__":
    main()
