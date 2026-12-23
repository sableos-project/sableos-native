#!/usr/bin/env bash
# The SableOS shell for the Zinwa Q25, without a whole image: build it on this
# PC and run it on the phone until the next restart. Nothing is flashed.
#
#   q25-shell.sh check              what CI runs: Marathon's build and all tests
#   q25-shell.sh build              the shell for the phone (arm64, cross-compiled)
#   q25-shell.sh deploy <phone>     copy it over ssh and switch to it
#   q25-shell.sh revert <phone>     back to the installed shell
#
# <phone> is its address, such as 192.168.1.20, with Remote connection on.
# ssh and sudo ask for the phone's password; it is not stored.
#
# The first build makes a container image with every package CI and the phone
# build need (a download of about 3.3 GB, 10 GB unpacked). Later
# builds compile only what changed.
#
# Env: SABLE_WORK  build folder (default ~/.cache/sable-q25)
#      SABLE_REF   branch or commit to build (default: the Q25 branch below)
#      SABLE_DPI   the phone's DPI (default 280, the design's; Marathon's is 240)
set -Eeuo pipefail
trap 'echo "Stopped by an error at line $LINENO of $(basename "$0"). The step above did not finish." >&2' ERR

here=$(cd "$(dirname "$0")" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
work=${SABLE_WORK:-$HOME/.cache/sable-q25}
# SableOS on the Marathon release the phone runs, so that the shell matches
# the services installed beside it.
ref=${SABLE_REF:-origin/q25/26121101-first-slice}
image=sable-q25-shell
dpi=${SABLE_DPI:-280}
[[ $dpi =~ ^[1-9][0-9]{2}$ ]] || { echo "SABLE_DPI is a number such as 280" >&2; exit 2; }
bin=$work/build/shell/marathon-shell-bin

if command -v podman >/dev/null; then
    engine=podman
    as_user=(--userns=keep-id)
elif command -v docker >/dev/null; then
    engine=docker
    as_user=(--user "$(id -u):$(id -g)")
else
    echo "Neither podman nor docker is installed: run sable/scripts/setup-ubuntu.sh" >&2
    exit 2
fi

usage() {
    sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
}

apkbuild() {
    sed -n "s/^$1=//p" "$work/src/packaging/packages/marathon-shell/APKBUILD"
}

build() {
    mkdir -p "$work/build" "$work/cargo"
    if [ -e "$work/src/.git" ]; then
        git -C "$work/src" checkout -q --detach "$(git -C "$root" rev-parse "$ref^{commit}")"
    else
        git -C "$root" worktree prune
        git -C "$root" worktree add -q --detach "$work/src" "$ref"
    fi
    echo "== Source: $(git -C "$work/src" log -1 --format='%h %s')"

    local context
    context=$(mktemp -d)
    cp "$here/shell/"* "$work/src/scripts/ci/build-and-test.sh" \
        "$work/src/packaging/packages/marathon-shell/APKBUILD" "$context/"
    echo "== Container image $image (the first time downloads the packages)"
    "$engine" build -t "$image" -f "$context/Containerfile" "$context"
    rm -rf "$context"

    echo "== Building marathon-shell-bin for arm64"
    local start version
    start=$(date +%s)
    version=$(apkbuild pkgver)-r$(apkbuild pkgrel)
    "$engine" run --rm "${as_user[@]}" -e HOME=/work -e CARGO_HOME=/work/cargo \
        -v "$work/src:/src" -v "$work:/work" -v "$here/shell/toolchain.cmake:/toolchain.cmake:ro" \
        "$image" sh -euc '
            # The phone package'"'"'s flags.
            o="-O3 -DNDEBUG -ftree-vectorize -ffp-contract=fast"
            cmake -S /src -B /work/build -G Ninja -DCMAKE_TOOLCHAIN_FILE=/toolchain.cmake \
                -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS_RELEASE="$o" -DCMAKE_CXX_FLAGS_RELEASE="$o" \
                -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib \
                -DCMAKE_SKIP_BUILD_RPATH=TRUE -DCMAKE_BUILD_WITH_INSTALL_RPATH=TRUE \
                -DCMAKE_INSTALL_RPATH="\$ORIGIN" -DMARATHON_REQUIRE_INPUT_SUPPORT=ON \
                -DQT_QML_GENERATE_QMLLS_INI=OFF -DBUILD_TESTING=OFF \
                -DMARATHON_CARGO_PROFILE=dev-fast -DMARATHON_VERSION="$1"
            cmake --build /work/build --target marathon-shell-bin
            sed -n "s/^Version: //p" /sysroot/usr/lib/pkgconfig/Qt6Core.pc >/work/qt-version' sh "$version"
    echo "== Built in $(($(date +%s) - start)) s: $bin"
    ls -l "$bin"
}

# One ssh connection for the whole run, so the password is asked once.
connect() {
    phone=$1
    control=$(mktemp -d)
    ssh_opts=(-o ControlMaster=auto -o "ControlPath=$control/s" -o ControlPersist=60 -o ConnectTimeout=20)
    trap 'ssh "${ssh_opts[@]}" -O exit "user@$phone" 2>/dev/null || true; rm -rf "$control"' EXIT
    ssh "${ssh_opts[@]}" "user@$phone" true
}

on_phone() {
    ssh "${ssh_opts[@]}" "user@$phone" "$@"
}

# Runs phone.sh as root there; -t so that sudo can ask for the password.
root_on_phone() {
    on_phone 'cat >/tmp/sable-phone.sh' <"$here/shell/phone.sh"
    ssh -t "${ssh_opts[@]}" "user@$phone" \
        "\$(command -v sudo || command -v doas) sh /tmp/sable-phone.sh $*"
}

deploy() {
    [ -f "$bin" ] || { echo "Nothing built yet: run $0 build" >&2; exit 1; }
    connect "$1"
    local ours theirs sum
    ours=$(cat "$work/qt-version")
    # From the library's name: the phone's image need not have apk.
    theirs=$(on_phone 'ls /usr/lib/libQt6Qml.so.6.*' | sed -n 's/.*\.so\.\([0-9]*\.[0-9]*\.[0-9]*\)$/\1/p')
    echo "== Connected. The phone has Qt $theirs; the shell was built for $ours"
    if [ "$ours" != "$theirs" ]; then
        echo "The phone has Qt '$theirs' and this shell was built for $ours, so it would not start. Nothing was changed." >&2
        exit 1
    fi
    echo "== Copying the shell to the phone"
    sum=$(sha256sum "$bin" | cut -d' ' -f1)
    gzip -1c "$bin" | on_phone 'gzip -dc >/tmp/marathon-shell-bin.sable'
    if [ "$(on_phone 'sha256sum /tmp/marathon-shell-bin.sable' | cut -d' ' -f1)" != "$sum" ]; then
        echo "The copy on the phone is damaged. Nothing was changed; run deploy again." >&2
        exit 1
    fi
    root_on_phone deploy "$dpi"
}

case "${1:-}" in
build) build ;;
check) SABLE_CACHE=$work/ci-cache exec "$root/sable/scripts/build-marathon.sh" ;;
deploy | revert)
    [ $# -eq 2 ] || { usage; exit 2; }
    if [ "$1" = deploy ]; then
        deploy "$2"
    else
        connect "$2"
        root_on_phone revert
    fi
    ;;
*)
    usage
    exit 2
    ;;
esac
