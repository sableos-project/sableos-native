#!/usr/bin/env bash
# SableOS for the Unihertz Titan 2: builds what goes onto the phone, on this
# PC. Nothing here writes to a phone. INSTALL.md has the steps that do.
#
#   titan2.sh sources               Serlk's kernel, tools and boot menu
#   titan2.sh kernel                the Linux kernel, its boards and modules
#   titan2.sh system                SableOS itself, first as a Q25 image,
#                                   which "image" makes the Titan 2's out of
#   titan2.sh camera                Marathon's camera library with the Titan 2's
#                                   cameras added
#   titan2.sh backup <folder>       copy the partitions that matter from a
#                                   phone in TWRP into a new folder; it only
#                                   reads the phone
#   titan2.sh image <backup>        the system for the phone that the backup
#                                   is of: out/sableos.img in the build folder
#   titan2.sh bootmenu <backup>     the start menu with that phone's Android
#                                   in it: out/bootmenu.img
#   titan2.sh all <backup>          all of it
#
# The image and the menu have parts of that one phone in them (radio
# calibration, addresses, its Android's kernel). They are for that phone only
# and are not to be shared. "image none" makes an image without them, whose
# Wi-Fi and loudspeaker do not work.
#
# Env: SABLE_WORK  build folder (default ~/.cache/sable-titan2; about 60 GB)
#      SSH_KEY     the public key that may sign in as root over USB
#                  (default ~/.ssh/id_ed25519.pub, if there is one)
#                  Without one, the rescue entry lets anyone with a cable in
#      VENDOR_IMG  the stock vendor partition, for the loudspeaker's file
#                  (default: vendor_a.img in the backup)
#      Q25_IMAGE   a finished Q25 image to use instead of building "system"
#      SABLE_REF   branch or commit that "system" builds (default: the Q25's)
#      JOBS        how many compilers at once (default: one per core)
set -Eeuo pipefail
trap 'echo "Stopped by an error at line $LINENO of $(basename "$0"). The step above did not finish." >&2' ERR

here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
# Serlk's scripts compare real paths.
work=$(realpath -m "${SABLE_WORK:-$HOME/.cache/sable-titan2}")
# SableOS on the Marathon release that the image starts from, as on the Q25.
ref=${SABLE_REF:-origin/q25/26121101-first-slice}
tools=$work/titan2-tools
out=$work/out
# Serlk's sources as they were tested together (his status page of 2026-11-27).
tools_rev=d3f83853e8f01f7ab197faa5756c0a5945d2cd7a
boot_rev=358b88c8a3c011d0d83d7c8aa285171d324432a7
linux_rev=fbb73db066ac2a04eaaa7052e6f07fd2b10ea027
camera_rev=9ef92f24ab1f402a664c2c0efa86a06c8763099f
llvm=LLVM-21.1.8-Linux-X64
llvm_sum=b3b7f2801d15d50736acea3c73982994d025b01c2f035b91ae3b49d1b575732b
export CLANG_DIR=$tools/toolchains/$llvm
# May sign in to the rescue system and the installed one; Serlk's scripts read it.
export AUTHORIZED_KEYS=${SSH_KEY:-$HOME/.ssh/id_ed25519.pub}
# What the backup holds, and what a menu and an image need of it.
partitions=(boot_a init_boot_a vendor_boot_a dtbo_a vbmeta_a misc
    protect1 protect2 nvdata nvcfg nvram proinfo seccfg)

usage() {
    sed -n '2,/^set -Eeuo/p' "$0" | sed '$d; s/^# \{0,1\}//'
}

die() {
    echo "$*" >&2
    exit 1
}

need_docker() {
    command -v docker >/dev/null || die "Docker is not installed. Serlk's build scripts need it."
}

# One commit of a repository, Serlk's unless $1 names another owner, in $2.
fetch() {
    local repo=$1
    [[ $repo == */* ]] || repo=Serlk/$repo
    if [ "$(git -C "$2" rev-parse HEAD 2>/dev/null)" != "$3" ] || [ ! -e "$2/.git" ]; then
        echo "== $1 ${3:0:12}"
        git init -q "$2"
        git -C "$2" fetch -q --depth 1 "https://github.com/$repo" "$3"
        git -C "$2" checkout -q --force --detach FETCH_HEAD
    fi
}

# patched <folder> <base commit> <patch>...: that commit with these patches,
# made again only when one of them has changed.
patched() {
    local tree=$1 base=$2 stamp="$1.patches" patch want
    shift 2
    want="$base $(cat "$@" | sha256sum | cut -d' ' -f1)"
    [ "$(cat "$stamp" 2>/dev/null)" != "$want" ] || return 0
    echo "== $# patches for $(basename "$tree")"
    rm -f "$stamp"
    git -C "$tree" checkout -q --force --detach "$base"
    git -C "$tree" clean -fdq
    for patch in "$@"; do
        git -C "$tree" apply --whitespace=nowarn "$patch" || die "$(basename "$patch") does not fit"
    done
    echo "$want" >"$stamp"
}

sources() {
    need_docker
    mkdir -p "$work" "$out"
    fetch titan2-tools "$tools" "$tools_rev"
    fetch titan2-boot "$tools/titan2-boot" "$boot_rev"
    fetch titan2-linux "$tools/linux" "$linux_rev"
    fetch titan2-camera "$tools/titan2-camera" "$camera_rev"
    if [ ! -x "$CLANG_DIR/bin/clang" ]; then
        echo "== The compiler (2 GB, once; 11 GB unpacked)"
        curl -fL --retry 5 -C - -o "$work/$llvm.tar.xz" \
            "https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.8/$llvm.tar.xz"
        if ! echo "$llvm_sum  $work/$llvm.tar.xz" | sha256sum -c --quiet; then
            rm -f "${work:?}/${llvm:?}.tar.xz"
            die "The download is damaged and was removed. Run this again."
        fi
        mkdir -p "$CLANG_DIR.new"
        tar -xJf "$work/$llvm.tar.xz" -C "$CLANG_DIR.new" --strip-components=1
        mv "$CLANG_DIR.new" "$CLANG_DIR"
        rm "${work:?}/${llvm:?}.tar.xz"
    fi

    # The cameras' drivers, and this device's own fixes.
    patched "$tools/linux" "$linux_rev" "$tools"/titan2-camera/kernel/patches/*.patch "$here"/kernel/patches/*.patch
    # SableOS's boards, and what the start does before systemd takes over.
    cp "$here"/kernel/*.dts "$here"/kernel/*.dtsi "$tools/linux/arch/arm64/boot/dts/mediatek/"
    local lib=$tools/tools/initramfs/rootfs/etc/t2/rootlib.sh
    cp "$here/initramfs/sable.sh" "${lib%/*}/sable.sh"
    if ! grep -q sable_install_guard "$lib"; then
        # shellcheck disable=SC2016 # for the phone's shell to expand
        sed -i '/^t2_install_guard() {$/a\	if [ -x $NR/usr/lib/systemd/systemd ]; then . /etc/t2/sable.sh; sable_install_guard; return; fi' "$lib"
        grep -q sable_install_guard "$lib" || die "Serlk's rootlib.sh is not as expected"
    fi
    docker build -q -t titan2-kbuild "$tools/docker" >/dev/null
}

kernel() {
    sources
    echo "== The kernel"
    local configs=("$tools/titan2-camera/kernel/titan2-camera.config" "$here/kernel/sable.config")
    JOBS=${JOBS:-$(nproc)} FRAGMENTS="${configs[*]}" "$tools/scripts/build-mainline.sh"
    local built=$tools/out/mainline-build option missing=0
    # Options that something else turned off again.
    while read -r option; do
        grep -qxF "$option" "$built/.config" || {
            echo "not in the kernel: $option" >&2
            missing=1
        }
    done < <(grep -h '^CONFIG_' "${configs[@]}")
    [ $missing = 0 ] || die "The kernel lacks options that SableOS needs."
}

have_ref() {
    [ "$(git -C "$root" cat-file -t "$ref" 2>/dev/null)" = commit ] || git -C "$root" fetch -q origin
}

# A commit of $ref with the patches in shell/ that it does not have yet. It is
# in no branch, and the same patches make the same commit again.
patched_ref() {
    local index patch tree
    index=$(mktemp -d)
    (
        export GIT_INDEX_FILE=$index/index
        cd "$root"
        git read-tree "$ref"
        for patch in "$here"/shell/*.patch; do
            git apply --cached --check -R "$patch" 2>/dev/null || git apply --cached "$patch" ||
                die "$(basename "$patch") does not fit $ref"
        done
        tree=$(git write-tree)
        export GIT_AUTHOR_NAME=titan2.sh GIT_AUTHOR_EMAIL=titan2@localhost GIT_AUTHOR_DATE="@0 +0000"
        export GIT_COMMITTER_NAME=titan2.sh GIT_COMMITTER_EMAIL=titan2@localhost GIT_COMMITTER_DATE="@0 +0000"
        git commit-tree "$tree" -p "$ref^{commit}" -m "$(git log -1 --format=%s "$ref"), with the Titan 2's patches"
    )
    rm -r "${index:?}"
}

system() {
    local with_patches
    have_ref
    # Its own folder, as the Q25's may be on another branch.
    git -C "$root" grep -q TOUCH_KEYS "$ref" -- crates/marathon-shell-native/src/device.rs ||
        die "$ref does not know the Titan 2's keys yet. SABLE_REF names another branch or commit."
    with_patches=$(patched_ref)
    SABLE_WORK=$work/q25 SABLE_REF=$with_patches SABLE_DPI=480 "$here/../zinwa-q25/q25-shell.sh" image
}

# Marathon's libcamera, as the image has it, with the Titan 2's cameras.
camera() {
    local folder=$work/libcamera recipe=packaging/packages/libcamera commit
    need_docker
    have_ref
    mkdir -p "$folder/out"
    rm -rf "${folder:?}/packaging"
    git -C "$root" archive "$ref" "$recipe" | tar -x -C "$folder"
    commit=$(sed -n 's/^_commit=//p' "$folder/$recipe/APKBUILD")
    [ -n "$commit" ] || die "Marathon's recipe for libcamera is not as expected"
    fetch libcamera-org/libcamera "$folder/source" "$commit"
    patched "$folder/source" "$commit" "$folder/$recipe"/*.patch "$here"/camera/*.patch
    echo "== The camera library"
    docker build -q -t sable-titan2-camera -f "$here/camera/Containerfile" "$here/camera" >/dev/null
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e JOBS="${JOBS:-}" \
        -v "$folder/source:/src" -v "$folder/out:/out" sable-titan2-camera /camera/build.sh
}

backup() {
    local folder=$1 part want
    if [ -e "$folder" ] || [ -e "$folder.part" ]; then
        die "$folder or $folder.part is there already: give a new folder"
    fi
    [ -n "$(adb shell getprop ro.twrp.version | tr -d '\r')" ] || die "The phone is not in TWRP."
    [ "$(adb shell getprop ro.boot.slot_suffix | tr -d '\r')" = _a ] ||
        die "The phone does not run from slot A. Stop here."
    mkdir -p "$folder.part"
    chmod 700 "$folder.part"
    for part in "${partitions[@]}"; do
        echo "== $part"
        adb pull "/dev/block/by-name/$part" "$folder.part/$part.img"
        want=$(adb shell sha256sum "/dev/block/by-name/$part" | cut -d' ' -f1)
        [ "$(sha256sum <"$folder.part/$part.img" | cut -d' ' -f1)" = "$want" ] ||
            die "$part was not copied right. Run this again with a new folder."
    done
    # The loudspeaker's file is in there.
    if adb shell '[ -e /dev/block/mapper/vendor_a ]'; then
        adb pull /dev/block/mapper/vendor_a "$folder.part/vendor_a.img"
    else
        echo "No vendor partition in the backup, so the loudspeaker would stay silent. Either choose" >&2
        echo "Mount, then Vendor, in TWRP and make a new backup, or give \"image\" the stock one as VENDOR_IMG." >&2
    fi
    (cd "$folder.part" && sha256sum ./*.img >SHA256SUMS)
    mv "$folder.part" "$folder"
    echo "The backup is in $folder. Copy it to a second computer or drive before going on."
}

check_backup() {
    local part
    [ -f "$1/SHA256SUMS" ] || die "$1 is not a backup made by \"titan2.sh backup\""
    (cd "$1" && sha256sum -c --quiet SHA256SUMS) || die "The backup in $1 is damaged."
    for part in "${partitions[@]}"; do
        [ -s "$1/$part.img" ] || die "The backup in $1 has no $part"
    done
}

# in_container [docker options] -- command
in_container() {
    local options=()
    while [ "$1" != -- ]; do
        options+=("$1")
        shift
    done
    shift
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp "${options[@]}" sable-titan2-image "$@"
}

# The files of this one phone that Linux loads, from its backup into $2.
phone_files() {
    local backup vendor=${VENDOR_IMG:-$1/vendor_a.img} to=$2 file
    backup=$(realpath "$1")
    mkdir -p "$to/mediatek/mt6878"
    for file in WIFI BT_Addr; do
        in_container -v "$backup:/backup:ro" -v "$to:/to" -- \
            debugfs -R "dump /APCFG/APRDEB/$file /to/mediatek/mt6878/$file" /backup/nvdata.img 2>/dev/null
        [ -s "$to/mediatek/mt6878/$file" ] || die "The backup's nvdata has no $file"
    done
    if [ -f "$vendor" ]; then
        in_container -v "$(realpath "$vendor"):/vendor.img:ro" -v "$to:/to" -- sh -euc '
            if fsck.erofs --extract=/tmp/vendor /vendor.img >/dev/null 2>&1; then
                cp /tmp/vendor/firmware/frsm-spk1.bin /to/
            else
                debugfs -R "dump /firmware/frsm-spk1.bin /to/frsm-spk1.bin" /vendor.img 2>/dev/null
            fi'
    fi
    [ -s "$to/frsm-spk1.bin" ] ||
        echo "No frsm-spk1.bin: the loudspeaker will stay silent (VENDOR_IMG gives it)." >&2
}

image() {
    local backup=$1 built=$tools/out/mainline-build camera=$work/libcamera/out/usr q25=${Q25_IMAGE:-} parts version options=()
    [ "$backup" = none ] || check_backup "$backup"
    [ -f "$built/arch/arm64/boot/Image.gz" ] || die "There is no kernel yet: run $0 kernel"
    if [ -z "$q25" ]; then
        q25=$(find "$work/q25/images" -name 'zinwa-q25_sableos_*.ext4.zst' 2>/dev/null | sort -V | tail -n 1)
        [ -n "$q25" ] || die "There is no SableOS to put on it yet: run $0 system"
    fi
    [ -f "$camera/lib/libcamera/ipa/ipa_softisp.so.sign" ] || die "There is no camera library yet: run $0 camera"
    sources
    docker build -q -t sable-titan2-image -f "$here/image/Containerfile" "$here/image" >/dev/null

    # Removed at the end: it has the phone's own files in it.
    parts=$(mktemp -d "$work/image.XXXXXX")
    # shellcheck disable=SC2064 # this folder, whatever happens to the name
    trap "rm -rf '${parts:?}'" EXIT
    mkdir -p "$parts/build/dtbs" "$parts/phone" "$parts/tmp" "$out"
    "$tools/tools/initramfs/build.sh" "$tools/out/sable-initramfs.gz"
    cp "$tools/out/sable-initramfs.gz" "$parts/build/initramfs"
    cp "$built/arch/arm64/boot/Image.gz" "$parts/build/"
    cp "$built"/arch/arm64/boot/dts/mediatek/mt6878-unihertz-titan2*.dtb "$parts/build/dtbs/"
    cp -a "$built/modules" "$camera" "$parts/build/"
    mkdir -p "$parts/build/usr/share/libcamera/ipa/softisp"
    cp "$here"/camera/tuning/*.yaml "$parts/build/usr/share/libcamera/ipa/softisp/"
    if [ "$backup" != none ]; then
        phone_files "$backup" "$parts/phone"
        options+=(--phone /parts/phone)
    fi
    if [ -f "$AUTHORIZED_KEYS" ]; then
        cp "$AUTHORIZED_KEYS" "$parts/ssh-key"
        options+=(--ssh-key /parts/ssh-key)
    fi
    version=$(basename "$q25" | sed -n 's/.*_\([0-9]*\)\.ext4\.zst$/\1/p')
    in_container -e TMPDIR=/parts/tmp -v "$parts:/parts" -v "$here/image:/image:ro" -v "$tools:/tools:ro" \
        -v "$(realpath "$q25"):/q25.ext4.zst:ro" -v "$out:/out" -- \
        python3 -I /image/convert.py /q25.ext4.zst /parts/build /out/sableos.img \
        --version "$version" --tools /tools "${options[@]}"
    (cd "$out" && sha256sum sableos.img >sableos.img.sha256)
    ls -lh "$out/sableos.img"
}

# Whether a boot image is Serlk's menu, which is compressed after the first page.
has_menu() {
    python3 -I -c '
import sys, zlib
boot = open(sys.argv[1], "rb").read()[4096:]
if boot[:2] == b"\x1f\x8b":
    boot = zlib.decompressobj(31).decompress(boot)
sys.exit(b"titan2-boot" not in boot)' "$1"
}

bootmenu() {
    check_backup "$1"
    [ -f "$tools/out/mainline-build/arch/arm64/boot/Image.gz" ] || die "There is no kernel yet: run $0 kernel"
    ! has_menu "$1/boot_a.img" ||
        die "This backup's boot_a has the start menu in it already: use the backup from before that."
    sources
    # Serlk's script reads it from inside its own folder. On the phone "SableOS"
    # comes from the menu's "Linux partition"; the one in boot_a is for a
    # system that does not start from there.
    mkdir -p "$tools/backup" "$out"
    cp "$1/boot_a.img" "$tools/backup/boot_a.img"
    ANDROID_BOOT=$tools/backup/boot_a.img OUT=out/sable-bootmenu UFS=1 LINUX_ROOT=part:linux \
        CMDLINE="console=tty0 systemd.gpt_auto=0 systemd.confext=0 systemd.sysext=0 loglevel=7 sable.gpu=off" \
        VARIANTS=sable-fb DEFAULT=android "$tools/scripts/make-bootmenu.sh"
    cp "$tools/out/sable-bootmenu/boot.img" "$out/bootmenu.img"
    (cd "$out" && sha256sum bootmenu.img >bootmenu.img.sha256)
    ls -lh "$out/bootmenu.img"
}

case "${1:-}" in
sources | kernel | system | camera)
    [ $# -eq 1 ] || { usage; exit 2; }
    "$1"
    ;;
backup | image | bootmenu)
    [ $# -eq 2 ] || { usage; exit 2; }
    "$1" "$2"
    ;;
all)
    [ $# -eq 2 ] || { usage; exit 2; }
    check_backup "$2"
    kernel
    [ -n "${Q25_IMAGE:-}" ] || system
    camera
    bootmenu "$2"
    image "$2"
    echo "Next: sable/device/unihertz-titan2/INSTALL.md"
    ;;
*)
    usage
    exit 2
    ;;
esac
