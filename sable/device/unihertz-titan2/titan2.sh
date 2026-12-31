#!/usr/bin/env bash
# SableOS for the Unihertz Titan 2: builds what goes onto the phone, on this
# PC. Only "update" writes to a phone. INSTALL.md has the first installation.
#
#   titan2.sh sources               Serlk's kernel, tools and boot menu
#   titan2.sh kernel                the Linux kernel, its boards and modules
#   titan2.sh system                SableOS itself, first as a Q25 image,
#                                   which "image" makes the Titan 2's out of
#   titan2.sh camera                Marathon's camera library with the Titan 2's
#                                   cameras added
#   titan2.sh modem                 ModemManager with the Titan 2's modem, for
#                                   calls, texts and mobile data
#   titan2.sh fingerprint           Serlk's services for the fingerprint sensor
#   titan2.sh android               the graphics driver for Android apps: the
#                                   one in Marathon's Android is too old for
#                                   this phone's chip
#   titan2.sh backup <folder>       copy the partitions that matter from a
#                                   phone in TWRP into a new folder; it only
#                                   reads the phone
#   titan2.sh image <backup>        the system for the phone that the backup
#                                   is of: out/sableos.img in the build folder
#   titan2.sh bootmenu <backup>     the start menu with that phone's Android
#                                   in it: out/bootmenu.img
#   titan2.sh all <backup>          all of it
#   titan2.sh update [address]      put out/sableos.img on a phone that runs
#                                   SableOS already, over USB or at the given
#                                   address. Setup, accounts, files and
#                                   settings stay. The phone restarts
#
# The image and the menu have parts of that one phone in them (radio
# calibration, IMEI, addresses, its Android's kernel). They are for that phone only
# and are not to be shared. "image none" makes an image without them, whose
# Wi-Fi, loudspeaker and mobile network do not work.
#
# Env: SABLE_WORK  build folder (default ~/.cache/sable-titan2; about 70 GB)
#      SSH_KEY     the public key that may sign in as root over USB
#                  (default ~/.ssh/id_ed25519.pub, if there is one)
#                  Without one, the rescue entry lets anyone with a cable in
#      VENDOR_IMG  the stock vendor partition, for the loudspeaker's file
#                  (default: vendor_a.img in the backup)
#      Q25_IMAGE   a finished Q25 image to use instead of building "system"
#      SABLE_REF   branch or commit that "system" builds (default: what is
#                  checked out here)
#      JOBS        how many compilers at once (default: one per core)
set -Eeuo pipefail
trap 'echo "Stopped by an error at line $LINENO of $(basename "$0"). The step above did not finish." >&2' ERR

here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
# Serlk's scripts compare real paths.
work=$(realpath -m "${SABLE_WORK:-$HOME/.cache/sable-titan2}")
# The one source for every phone.
ref=${SABLE_REF:-HEAD}
tools=$work/titan2-tools
out=$work/out
# Serlk's sources as they were tested together (his status page of 2026-11-27).
tools_rev=d3f83853e8f01f7ab197faa5756c0a5945d2cd7a
boot_rev=358b88c8a3c011d0d83d7c8aa285171d324432a7
linux_rev=fbb73db066ac2a04eaaa7052e6f07fd2b10ea027
camera_rev=9ef92f24ab1f402a664c2c0efa86a06c8763099f
fingerprint_rev=3ebf8fdb348e3f86a83f6c5d7c31d342011abfab
# The loader for Android's libraries that his patches are for.
loader_rev=ee37eb21c91409fe0eed833d0a5a0aa6b931bb7b
# The ModemManager that his plugin is written for. The next versions change
# what the plugin uses of it.
modemmanager_rev=fcc9d19f5ed63eb6ca63e0f9af6d36d755c59a27
# The first Mesa with the Mali-G615 is 26.3; this one is 26.3.3.
mesa_rev=fdf425f62482414d8de33b623f2519819b5cb6a0
# Android's lists of the carriers' APNs, and of what tells their SIMs.
apns_rev=73f904fbeb872f5675cb5f18cd9dfb15856425a6
apns_sum=9e44015793ec01d0773123103dca19b181fbc5fdd43cfc1b1d5cfacbda622726
carriers_rev=bca387f553a4493c88e24455172225fd1049c91f
carriers_sum=a6a8cc44afb9ad091bda816da98e546c0d8eac86851ee28656ee6802e5ca0825
ndk=android-ndk-r29
ndk_sum=87e2bb7e9be5d6a1c6cdf5ec40dd4e0c6d07c30b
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

# One commit of a repository on GitHub, Serlk's unless $1 names another owner
# or is an address of its own, in $2.
fetch() {
    local repo=$1
    [[ $repo == */* ]] || repo=Serlk/$repo
    [[ $repo == https://* ]] || repo=https://github.com/$repo
    if [ "$(git -C "$2" rev-parse HEAD 2>/dev/null)" != "$3" ] || [ ! -e "$2/.git" ]; then
        echo "== ${1##*/} ${3:0:12}"
        git init -q "$2"
        git -C "$2" fetch -q --depth 1 "$repo" "$3"
        git -C "$2" checkout -q --force --detach FETCH_HEAD
    fi
}

# android_file <repository> <commit> <path> <sha256>, in the folder apns.
android_file() {
    local file=$work/apns/${3##*/}
    echo "$4  $file" | sha256sum -c --status 2>/dev/null && return
    echo "== ${3##*/}"
    mkdir -p "$work/apns"
    curl -fsSL --retry 5 "https://android.googlesource.com/$1/+/$2/$3?format=TEXT" | base64 -d >"$file.new"
    echo "$4  $file.new" | sha256sum -c --quiet || die "The download is damaged. Run this again."
    mv "$file.new" "$file"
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
    fetch titan2-fingerprint "$tools/titan2-fingerprint" "$fingerprint_rev"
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

    # The drivers of the cameras and the fingerprint sensor, and this device's own fixes.
    patched "$tools/linux" "$linux_rev" "$tools"/titan2-camera/kernel/patches/*.patch "$here"/kernel/patches/*.patch \
        "$tools"/titan2-fingerprint/kernel/patches/*.patch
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
    local configs=("$tools/titan2-camera/kernel/titan2-camera.config"
        "$tools/titan2-fingerprint/kernel/titan2-fingerprint.config" "$here/kernel/sable.config")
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

system() {
    have_ref
    # Its own folder, as the Q25's may be on another branch.
    git -C "$root" grep -q TOUCH_KEYS "$ref" -- crates/marathon-shell-native/src/device.rs ||
        die "$ref does not know the Titan 2's keys yet. SABLE_REF names another branch or commit."
    [ "$ref" != HEAD ] || git -C "$root" diff --quiet HEAD -- . ':!sable/device/unihertz-titan2' ||
        echo "Changes that are not committed are not in this build."
    SABLE_WORK=$work/q25 SABLE_REF=$ref SABLE_DPI=480 "$here/../zinwa-q25/q25-shell.sh" image
    messages
}

# The service for texts, MMS and carrier codes, which the Q25's image has as
# Marathon built it: that one knows one SIM only.
messages() {
    local build=$work/q25/build/crates source=$work/q25/src/crates/marathon-telephonyd/data to=$work/messages/usr
    rm -rf "${to:?}"
    install -D -m 755 "$build/cargo/release/marathon-telephonyd" "$to/bin/marathon-telephonyd"
    install -D -m 644 "$build/marathon-mms-bearer@.service" "$to/lib/systemd/system/marathon-mms-bearer@.service"
    install -D -m 644 "$source/50-marathon-mms.rules" "$to/share/polkit-1/rules.d/50-marathon-mms.rules"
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

# ModemManager with Serlk's plugin for this modem, where the image has
# Marathon's with one for the Q25's.
modem() {
    local folder=$work/modem
    need_docker
    mkdir -p "$folder/out"
    fetch titan2-tools "$tools" "$tools_rev"
    fetch linux-mobile-broadband/ModemManager "$folder/source" "$modemmanager_rev"
    patched "$folder/source" "$modemmanager_rev" "$here"/modem/*.patch
    android_file device/sample "$apns_rev" etc/apns-full-conf.xml "$apns_sum"
    android_file platform/packages/providers/TelephonyProvider "$carriers_rev" \
        assets/latest_carrier_id/carrier_list.textpb "$carriers_sum"
    echo "== The modem's software"
    docker build -q -t sable-titan2-modem -f "$here/modem/Containerfile" "$here/modem" >/dev/null
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e JOBS="${JOBS:-}" -v "$tools/tools:/tools:ro" \
        -v "$folder/source:/src" -v "$folder/out:/out" sable-titan2-modem /modem/build.sh
}

# The fingerprint sensor's services, and what loads Android's libraries for them.
# The maker's own programs are not among them: the phone copies those from its Android.
fingerprint() {
    local folder=$work/fingerprint
    need_docker
    mkdir -p "$folder/out"
    fetch titan2-tools "$tools" "$tools_rev"
    fetch titan2-fingerprint "$tools/titan2-fingerprint" "$fingerprint_rev"
    fetch https://gitlab.com/android_translation_layer/bionic_translation.git "$folder/loader" "$loader_rev"
    patched "$folder/loader" "$loader_rev" \
        "$tools"/tools/titan2-vendor-runtime/patches/bionic_translation/*.patch "$here"/fingerprint/*.patch
    echo "== The fingerprint sensor's services"
    docker build -q -t sable-titan2-modem -f "$here/modem/Containerfile" "$here/modem" >/dev/null
    docker build -q -t sable-titan2-fingerprint -f "$here/fingerprint/Containerfile" "$here/fingerprint" >/dev/null
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e JOBS="${JOBS:-}" -v "$folder/loader:/loader:ro" \
        -v "$tools/titan2-fingerprint:/source:ro" -v "$tools/tools/titan2-vendor-runtime:/runtime:ro" \
        -v "$folder/out:/out" sable-titan2-fingerprint /fingerprint/build.sh
}

# Mesa for the Android that runs Android apps.
android() {
    local folder=$work/android-mesa
    need_docker
    mkdir -p "$folder/out"
    if [ ! -d "$folder/$ndk" ]; then
        if ! echo "$ndk_sum  $folder/$ndk.zip" | sha1sum -c --status 2>/dev/null; then
            echo "== Google's compiler for Android (750 MB, once)"
            curl -fL --retry 5 -C - -o "$folder/$ndk.zip" "https://dl.google.com/android/repository/$ndk-linux.zip"
            if ! echo "$ndk_sum  $folder/$ndk.zip" | sha1sum -c --quiet; then
                rm -f "${folder:?}/${ndk:?}.zip"
                die "The download is damaged and was removed. Run this again."
            fi
        fi
    fi
    fetch chaotic-cx/mesa-mirror "$folder/source" "$mesa_rev"
    echo "== The graphics driver for Android apps"
    docker build -q -t sable-titan2-android-mesa -f "$here/android-mesa/Containerfile" "$here/android-mesa" >/dev/null
    if [ ! -d "$folder/$ndk" ]; then
        docker run --rm --user "$(id -u):$(id -g)" -v "$folder:/work" sable-titan2-android-mesa \
            sh -c "unzip -q -o /work/$ndk.zip '$ndk/toolchains/llvm/*' -d /work/new && mv /work/new/$ndk /work/ && rmdir /work/new"
        rm "${folder:?}/${ndk:?}.zip"
    fi
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e JOBS="${JOBS:-}" -v "$folder/$ndk:/ndk:ro" \
        -v "$folder/source:/src" -v "$folder/out:/out" sable-titan2-android-mesa /android-mesa/build.sh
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

# The files of this one phone that Linux loads, from its backup into $2, and
# those of its modem.
phone_files() {
    local backup vendor=${VENDOR_IMG:-$1/vendor_a.img} to=$2/firmware modem=$2/modem file
    backup=$(realpath "$1")
    mkdir -p "$to/mediatek/mt6878" "$modem"/{nvdata,protect_f,protect_s,nvcfg}
    for file in WIFI BT_Addr; do
        in_container -v "$backup:/backup:ro" -v "$to:/to" -- \
            debugfs -R "dump /APCFG/APRDEB/$file /to/mediatek/mt6878/$file" /backup/nvdata.img 2>/dev/null
        [ -s "$to/mediatek/mt6878/$file" ] || die "The backup's nvdata has no $file"
    done
    # The folders that Serlk's t2-ccci-fsd serves.
    # shellcheck disable=SC2016 # for the container's shell to expand
    in_container -v "$backup:/backup:ro" -v "$modem:/modem" -- sh -euc '
        for part in "nvdata /md nvdata" "nvdata /md_cmn nvdata" "protect1 /md protect_f" "protect2 /md protect_s" "nvcfg / nvcfg"; do
            set -- $part
            debugfs -R "rdump $2 /modem/$3" "/backup/$1.img" 2>/dev/null
        done
        rm -rf /modem/nvcfg/lost+found
        chmod -R u+rwX /modem'
    [ -d "$modem/nvdata/md/NVRAM" ] || die "The backup's nvdata has no files of the modem"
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
    local backup=$1 built=$tools/out/mainline-build camera=$work/libcamera/out/usr modem=$work/modem/out/usr
    local q25=${Q25_IMAGE:-} parts version options=()
    [ "$backup" = none ] || check_backup "$backup"
    [ -f "$built/arch/arm64/boot/Image.gz" ] || die "There is no kernel yet: run $0 kernel"
    if [ -z "$q25" ]; then
        q25=$(find "$work/q25/images" -name 'zinwa-q25_sableos_*.ext4.zst' 2>/dev/null | sort -V | tail -n 1)
        [ -n "$q25" ] || die "There is no SableOS to put on it yet: run $0 system"
    fi
    [ -f "$camera/lib/libcamera/ipa/ipa_softisp.so.sign" ] || die "There is no camera library yet: run $0 camera"
    [ -f "$work/android-mesa/out/lib64/libgallium_dri.so" ] ||
        die "There is no graphics driver for Android apps yet: run $0 android"
    [ -f "$work/fingerprint/out/usr/share/dbus-1/system.d/t2-fprintd.conf" ] ||
        die "There are no services for the fingerprint sensor yet: run $0 fingerprint"
    [ -f "$built/modules/lib/modules/$(ls "$built/modules/lib/modules")/kernel/drivers/input/misc/focaltech_fp.ko" ] ||
        die "The kernel is an old one: run $0 kernel"
    [ -f "$work/messages/usr/share/polkit-1/rules.d/50-marathon-mms.rules" ] ||
        die "There is no service for texts yet: run $0 system"
    if [ ! -f "$modem/bin/t2-sensors-cali" ] || [ ! -f "$work/apns/carrier_list.textpb" ]; then
        die "There is no software for the modem yet, or an old one: run $0 modem"
    fi
    sources
    docker build -q -t sable-titan2-image -f "$here/image/Containerfile" "$here/image" >/dev/null

    # Removed at the end: it has the phone's own files in it.
    parts=$(mktemp -d "$work/image.XXXXXX")
    # shellcheck disable=SC2064 # this folder, whatever happens to the name
    trap "rm -rf '${parts:?}'" EXIT
    mkdir -p "$parts/build/dtbs" "$parts/build/modem" "$parts/phone" "$parts/tmp" "$out"
    "$tools/tools/initramfs/build.sh" "$tools/out/sable-initramfs.gz"
    cp "$tools/out/sable-initramfs.gz" "$parts/build/initramfs"
    cp "$built/arch/arm64/boot/Image.gz" "$parts/build/"
    cp "$built"/arch/arm64/boot/dts/mediatek/mt6878-unihertz-titan2*.dtb "$parts/build/dtbs/"
    cp -a "$built/modules" "$camera" "$parts/build/"
    cp -a "$modem" "$parts/build/modem/"
    cp -a "$work/messages" "$parts/build/"
    cp -a "$work/fingerprint/out" "$parts/build/fingerprint"
    cp -a "$work/apns" "$here/../common/image/apns.py" "$parts/build/"
    mv "$parts/build/apns.py" "$parts/build/apns/"
    cp -a "$work/android-mesa/out" "$parts/build/android"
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

update() {
    local ssh=(ssh -o "UserKnownHostsFile=$HOME/.ssh/known_hosts_titan2" -o StrictHostKeyChecking=accept-new
        -o ConnectTimeout=10 "root@${1:-172.16.42.1}")
    local boot
    [ -f "$out/sableos.img" ] || die "There is no image yet: run $0 image"
    boot=$("${ssh[@]}" cat /proc/sys/kernel/random/boot_id) ||
        die "The phone does not answer. Connect it with the cable and start SableOS on it."
    "${ssh[@]}" 'cat >/run/sable-titan2-update.py' <"$here/image/update.py" ||
        die "The phone does not answer. Connect it with the cable and start SableOS on it."
    "${ssh[@]}" python3 -I /run/sable-titan2-update.py <"$out/sableos.img"
    # Until it restarts, the old system runs on from memory.
    restarted "$boot" 30 "${ssh[@]}" && return
    echo "== The phone did not restart. Asking again"
    "${ssh[@]}" systemctl reboot --ignore-inhibitors || true
    restarted "$boot" 30 "${ssh[@]}" ||
        die "The new system is on the phone, but it did not restart. Restart it by hand: hold the power key."
}

# Whether the phone leaves the start that it was in, within some seconds:
# restarted <its boot_id> <seconds> <ssh command...>
restarted() {
    local boot=$1 until=$((SECONDS + $2)) now
    shift 2
    while [ $SECONDS -lt $until ]; do
        now=$("$@" cat /proc/sys/kernel/random/boot_id 2>/dev/null) || return 0
        [ "$now" = "$boot" ] || return 0
        sleep 2
    done
    return 1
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
        VARIANTS=sable-fb DEFAULT="${MENU_DEFAULT:-android}" TIMEOUT="${MENU_SECONDS:-30}" "$tools/scripts/make-bootmenu.sh"
    cp "$tools/out/sable-bootmenu/boot.img" "$out/bootmenu.img"
    (cd "$out" && sha256sum bootmenu.img >bootmenu.img.sha256)
    ls -lh "$out/bootmenu.img"
}

case "${1:-}" in
sources | kernel | system | camera | modem | fingerprint | android)
    [ $# -eq 1 ] || { usage; exit 2; }
    "$1"
    ;;
backup | image | bootmenu)
    [ $# -eq 2 ] || { usage; exit 2; }
    "$1" "$2"
    ;;
update)
    [ $# -le 2 ] || { usage; exit 2; }
    update "${2:-}"
    ;;
all)
    [ $# -eq 2 ] || { usage; exit 2; }
    check_backup "$2"
    kernel
    [ -n "${Q25_IMAGE:-}" ] || system
    camera
    modem
    fingerprint
    android
    bootmenu "$2"
    image "$2"
    echo "Next: sable/device/unihertz-titan2/INSTALL.md"
    ;;
*)
    usage
    exit 2
    ;;
esac
