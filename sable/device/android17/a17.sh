#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 SableOS contributors
# SPDX-License-Identifier: Apache-2.0
#
# a17.sh: a test image of Android 17 for the Android apps, on an x86_64 PC.
#
#   a17.sh check    whether this PC has the room for it
#   a17.sh sync     fetch the sources (150 GB or more; run it again to go on)
#   a17.sh patch    put Waydroid's and Marathon's changes on them
#   a17.sh build    compile (hours; run it again to go on)
#
# Everything is in $A17_DIR (default: /srv/sable-build/android17). Nothing here
# touches a phone or the Android that SableOS ships.
# shellcheck disable=SC2016 # The container expands these scripts, not this shell.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=${A17_DIR:-/srv/sable-build/android17}
image=sableos-android17
engine=${ENGINE:-$(command -v docker || command -v podman)} || {
    echo "Docker or Podman is needed." >&2
    exit 1
}
# Read once, so that a build can be told apart from another.
marathon_rev=f79f1dc
# What the sources and a build of them take, and what compiling needs.
need_gb=400
need_ram_gb=60

say() { printf '== %s\n' "$*"; }
die() { printf '%s\n' "$*" >&2; exit 1; }

folder() {
    mkdir -p "$work" 2>/dev/null || die "Can't make $work. Set A17_DIR to a folder of yours, or make it: sudo install -d -o $USER $work"
}

check() {
    folder
    local free used ram ok=yes
    free=$(df -BG --output=avail "$work" | tail -n1 | tr -dc 0-9)
    used=$(du -sBG "$work" 2>/dev/null | cut -f1 | tr -dc 0-9)
    ram=$(awk '/^MemTotal|^SwapTotal/ {s += $2} END {print int(s / 1048576)}' /proc/meminfo)
    say "$(nproc) cores, $ram GB of memory and swap, $free GB free in $work"
    if [ $((free + used)) -lt "$need_gb" ]; then
        echo "The sources and a build of them need about $need_gb GB. Set A17_DIR to a folder on a larger disk."
        ok=
    fi
    if [ "$ram" -lt "$need_ram_gb" ]; then
        echo "Compiling needs about $need_ram_gb GB of memory and swap together."
        ok=
    fi
    [ -n "$ok" ] && say "Enough for Android 17"
}

container() {
    "$engine" image inspect "$image" >/dev/null 2>&1 ||
        "$engine" build -t "$image" -f "$here/Containerfile" "$here"
}

run() {
    local tty=()
    [ -t 1 ] && tty=(-t)
    mkdir -p "$work/home" "$work/lineage"
    "$engine" run --rm "${tty[@]}" --init --user "$(id -u):$(id -g)" --security-opt seccomp=unconfined \
        -e HOME=/work/home -e USER=build-user -e LC_ALL=C.UTF-8 -e "JOBS=${JOBS:-}" \
        -v "$work:/work" -v "$here:/a17:ro" -w /work/lineage "$image" bash -euo pipefail -c "$1"
}

sync() {
    check || [ -n "${FORCE:-}" ] || die "Not started. FORCE=1 starts it anyway."
    container
    say "Fetching the sources. It can be stopped and started again."
    run '
        git config --global user.name SableOS
        git config --global user.email noreply@localhost
        git config --global color.ui false
        [ -d .repo/manifests ] || repo init -q -u https://github.com/LineageOS/android -b lineage-24.0 \
            --depth=1 --git-lfs -g default,-darwin,-mips
        mkdir -p .repo/local_manifests
        [ -d ../waydroid ] || git clone -q --depth 1 -b LuneOS-17.0 \
            https://github.com/webOS-ports/android_vendor_waydroid ../waydroid
        cp ../waydroid/manifest_scripts/manifests-37/*.xml /a17/manifests/*.xml .repo/local_manifests/
        # Google turns away too many at once; the second round fetches what the first could not.
        repo sync -c -j8 --no-tags --no-clone-bundle --retry-fetches=5 || repo sync -c -j2 --no-tags --no-clone-bundle --retry-fetches=5
        repo manifest -r -o ../sources.xml
    '
    say "The sources are here. Next: $0 patch"
}

patch() {
    container
    say "Marathon's changes"
    run '
        if [ ! -d ../marathon-deckard ]; then
            git clone -q https://github.com/patrickjquinn/Marathon-Deckard ../marathon-deckard
        fi
        git -C ../marathon-deckard checkout -q '"$marathon_rev"'
        /a17/apply.sh . ../marathon-deckard
    '
    say "Patched. Next: $0 build"
}

build() {
    container
    say "Compiling. The whole log is in $work/build.log"
    run '
        # Two gigabytes for each job, or Java and the linker run out.
        ram=$(awk "/^MemTotal/ {print int(\$2 / 2097152)}" /proc/meminfo)
        cores=$(nproc)
        jobs=${JOBS:-$((ram < cores ? ram : cores))}
        export SKIP_ABI_CHECKS=true SOONG_DISABLE_CLIPPY=true
        export BUILD_USERNAME=build-user BUILD_HOSTNAME=build-host
        set +eu
        source build/envsetup.sh >/dev/null
        source vendor/lineage/vars/aosp_target_release
        lunch "lineage_deckard_arm64_only-$aosp_target_release-user" || exit 1
        set -o pipefail
        m -j"$jobs" target-files-package otatools 2>&1 | tee ../build.log
    ' || {
        echo
        grep -m1 -A30 -E '^FAILED:|error:' "$work/build.log" | cut -c1-300 || true
        die "The build stopped. These lines are what I need."
    }
    say "Compiled"
}

case ${1:-} in
check | sync | patch | build) "$1" ;;
*)
    sed -n '/^# a17.sh:/,/^set -/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'
    exit 1
    ;;
esac
