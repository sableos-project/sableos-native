#!/usr/bin/env bash
# SableOS for the Zinwa Q25: build it on this PC and put it on the phone, as
# the shell alone until the next restart, or as a whole image that stays.
# Nothing is flashed.
#
#   q25-shell.sh check              what CI runs: Marathon's build and all tests
#   q25-shell.sh container          only the container image the rest builds in
#   q25-shell.sh build              the shell for the phone (arm64, cross-compiled)
#   q25-shell.sh deploy <phone>     copy it over ssh and switch to it
#   q25-shell.sh revert <phone>     back to the installed shell
#
#   q25-shell.sh image              the whole system: Marathon's release, which
#                                   it downloads, with SableOS in it
#   q25-shell.sh install <phone>    install the newest image next to the system
#                                   on the phone and restart into it. Files and
#                                   settings stay. The phone goes back by
#                                   itself if the image fails to start 3 times
#   q25-shell.sh update <phone>     all of it: the newest source, image, install
#   q25-shell.sh uninstall <phone>  back to Marathon
#   q25-shell.sh backlight <phone> try|keep|off
#                                   dim the screen with the PWM, for deeper
#                                   blacks. "try" restarts the phone with it
#                                   for one start; "keep" makes it stay
#   q25-shell.sh screenshots <phone> [folder] [app...]
#                                   open every app and its tabs on the phone,
#                                   take a picture of each and copy them to
#                                   the folder (default ~/sable-screenshots).
#                                   It closes the open apps. With names, such
#                                   as "calendar settings", only those
#   q25-shell.sh questions <phone>  ask Cosgrove 30 questions on the phone
#                                   and print how long each took and may take
#   q25-shell.sh android-auto on|off
#                                   put Google's Android Auto stub, which it
#                                   downloads, into the images made from now
#                                   on (off unless asked for)
#   q25-shell.sh google <file>|off  let images made from now on sign in to
#                                   Google, for calendars and Mail, as the
#                                   app that file is for: the JSON that
#                                   Google's console gives for a desktop app
#
# <phone> is its address, such as 192.168.1.20, with Remote connection on.
# ssh and sudo ask for the phone's password; it is not stored.
#
# The first build makes a container image with every package CI and the phone
# build need (a download of about 3.3 GB, 10 GB unpacked). Later
# builds compile only what changed.
#
# Env: SABLE_WORK  build folder (default ~/.cache/sable-q25)
#      SABLE_REF   branch or commit to build (default: checked-out HEAD)
#      SABLE_DPI   the phone's DPI (default: [sable] in devices/zinwa/q25/device.toml)
set -Eeuo pipefail
trap 'echo "Stopped by an error at line $LINENO of $(basename "$0"). The step above did not finish." >&2' ERR

here=$(cd "$(dirname "$0")" && pwd)
# What every phone gets; this folder has only what is the Q25's.
common=$(cd "$here/../common" && pwd)
root=$(git -C "$here" rev-parse --show-toplevel)
work=${SABLE_WORK:-$HOME/.cache/sable-q25}
# SableOS on the Marathon release the phone runs, so that the shell matches
# the services installed beside it.
ref=${SABLE_REF:-HEAD}
image=sable-q25-shell
dpi=${SABLE_DPI:-$(python3 "$root/tools/devices/devices.py" screens zinwa-q25 | sed -n 's/.*"dpi": \([0-9]*\).*/\1/p')}
[[ $dpi =~ ^[1-9][0-9]{2}$ ]] || { echo "SABLE_DPI is a number such as 280" >&2; exit 2; }
bin=$work/build/shell/marathon-shell-bin
images=$work/images
# The Marathon release SableOS is on: its root image, and the checksum in its
# signed feed.
base=zinwa-q25_marathon_edge_26122801.ext4.zst
base_url=https://github.com/patrickjquinn/marathon-updates/releases/download/stable/zinwa-q25_marathon_edge/$base
base_sum=8f26796aab3e06f6a2a329ea1b9f770064c1ea841b34cb54bb29823e93335617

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

# The cross-compiler and Qt's tools in the container are x86_64 programs.
tag=(-t "$image")
if [ "$(uname -m)" != x86_64 ]; then
    tag+=(--platform linux/amd64)
    as_user+=(--platform linux/amd64)
fi

usage() {
    sed -n '2,/^set -Eeuo/p' "$0" | sed '$d; s/^# \{0,1\}//'
}

apkbuild() {
    sed -n "s/^$1=//p" "$work/src/packaging/packages/marathon-shell/APKBUILD"
}

# The source to build, in $work/src, and the container image to build it in.
prepare() {
    mkdir -p "$work/build" "$work/cargo"
    if [ -e "$work/src/.git" ]; then
        # Its own copy, where the names below are written over.
        git -C "$work/src" checkout -q --force --detach "$(git -C "$root" rev-parse "$ref^{commit}")"
    else
        git -C "$root" worktree prune
        git -C "$root" worktree add -q --detach "$work/src" "$ref"
    fi
    echo "== Source: $(git -C "$work/src" log -1 --format='%h %s')"
    python3 "$root/sable/scripts/name-sableos.py" "$work/src"

    local context
    context=$(mktemp -d)
    cp "$here/shell/"* "$common/image/extras.txt" "$work/src/scripts/ci/build-and-test.sh" \
        "$work/src/packaging/packages/marathon-shell/APKBUILD" "$context/"
    echo "== Container image $image (the first time downloads the packages)"
    "$engine" build "${tag[@]}" -f "$context/Containerfile" "$context"
    rm -rf "$context"
}

# $1 is the Rust profile: dev-fast, or release for an image, which takes
# longer to build, is smaller and faster, and has the apps, sabled and the
# packages of ../common/image/extras.txt too, installed into $work/system.
build() {
    local profile=$1
    prepare

    echo "== Building marathon-shell-bin for arm64"
    local start version
    start=$(date +%s)
    version=$(apkbuild pkgver)-r$(apkbuild pkgrel)
    "$engine" run --rm "${as_user[@]}" -e HOME=/work -e CARGO_HOME=/work/cargo \
        -v "$work/src:/src" -v "$work:/work" -v "$here/shell/toolchain.cmake:/toolchain.cmake:ro" \
        -v "$here/image:/image:ro" -v "$common/image:/common:ro" -v "$root:/sable:ro" \
        "$image" sh -euc '
            # The phone package'"'"'s flags.
            o="-O3 -DNDEBUG -ftree-vectorize -ffp-contract=fast"
            cmake -S /src -B /work/build -G Ninja -DCMAKE_TOOLCHAIN_FILE=/toolchain.cmake \
                -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS_RELEASE="$o" -DCMAKE_CXX_FLAGS_RELEASE="$o" \
                -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib \
                -DCMAKE_SKIP_BUILD_RPATH=TRUE -DCMAKE_BUILD_WITH_INSTALL_RPATH=TRUE \
                -DCMAKE_INSTALL_RPATH="\$ORIGIN" -DMARATHON_REQUIRE_INPUT_SUPPORT=ON \
                -DQT_QML_GENERATE_QMLLS_INI=OFF -DBUILD_TESTING=OFF \
                -DMARATHON_CARGO_PROFILE="$2" -DMARATHON_VERSION="$1"
            # Cargo first, on its own: it writes C++ headers that ninja does not
            # know it makes. In one run ninja looks at them before they change
            # and keeps the files compiled with the old ones, which crash.
            cmake --build /work/build --target marathon_shell_native_cargo marathon_app_native_cargo
            cmake --build /work/build --target marathon-shell-bin
            if [ "$2" = release ]; then
                # Mail'"'"'s Outlook sign-in; public, as in any app for a phone.
                MARATHON_DEFAULT_MICROSOFT_CLIENT_ID=$(cat /sable/sable/device/zinwa-q25/microsoft-client-id 2>/dev/null || true)
                export MARATHON_DEFAULT_MICROSOFT_CLIENT_ID
                # Google: the id, then what it calls a secret, which any
                # app on a phone gives away.
                if [ -e /work/google-client ]; then
                    { read -r MARATHON_DEFAULT_GOOGLE_CLIENT_ID; read -r MARATHON_DEFAULT_GOOGLE_CLIENT_SECRET; } </work/google-client
                    export MARATHON_DEFAULT_GOOGLE_CLIENT_ID MARATHON_DEFAULT_GOOGLE_CLIENT_SECRET
                fi
                cmake --build /work/build --target marathon-app-runner marathonsilicaplugin \
                    $(if grep -q "add_custom_target(marathon_crates_cargo" /src/crates/CMakeLists.txt; then
                        echo marathon_crates_cargo
                    else
                        echo marathon-radiod_cargo marathon-maild_cargo marathon-davd_cargo
                    fi)
                cmake -S /src/apps -B /work/build-apps -G Ninja -DCMAKE_TOOLCHAIN_FILE=/toolchain.cmake \
                    -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_FLAGS_RELEASE="$o" -DCMAKE_INSTALL_PREFIX=/usr \
                    -DMARATHON_APPS_DIR=/usr/share/marathon-apps -DCMAKE_SKIP_BUILD_RPATH=TRUE \
                    -DCMAKE_BUILD_WITH_INSTALL_RPATH=TRUE -DCMAKE_INSTALL_RPATH="\$ORIGIN" \
                    -DQT_QML_GENERATE_QMLLS_INI=OFF
                apps="music settings phone contacts messages email camera gallery calendar notes clock calculator files terminal
                    maps compass weather tasks reader printtogo vault spaces games"
                cmake --build /work/build-apps --target $(for app in $apps; do echo "$app" "${app}plugin"; done) \
                    shoal-pilot shoal-pilotplugin sablehealth
                rm -rf /work/system
                for app in $apps pilot sablehealth; do
                    DESTDIR=/work/system cmake --install "/work/build-apps/$app" >/dev/null
                done
                # The apps'"'"' controls: they pass the trackpad'"'"'s steps on.
                DESTDIR=/work/system cmake --install /work/build/marathon-silica >/dev/null
                # The browser: its plugin has the pages compiled in, so it is
                # built whenever they change. The engine stays the image'"'"'s.
                (cd /src && CARGO_TARGET_DIR=/work/build-pacific QMAKE=/usr/lib/qt6/bin/qmake \
                    /usr/local/bin/cargo-aarch64 build --release --locked --manifest-path apps/pacific/app/Cargo.toml)
                browser=/work/system/usr/share/marathon-apps/shipwright-pacific
                module=/work/system/usr/lib/qt6/qml/Shipwright/Pacific
                install -D -m 755 /work/build-pacific/release/libshipwright_pacific.so \
                    "$module/libShipwright_Pacific.so"
                install -m 644 /work/build-pacific/cxxqt/qml_modules/Shipwright/Pacific/qmldir \
                    /work/build-pacific/cxxqt/qml_modules/Shipwright/Pacific/plugin.qmltypes "$module/"
                install -D -m 644 /src/apps/pacific/manifest.json "$browser/manifest.json"
                install -D -m 644 /src/apps/pacific/shipwright-pacific.desktop /work/system/usr/share/applications/shipwright-pacific.desktop
                mkdir -p "$browser/ui"
                cp -rL /src/apps/pacific/ui/qml "$browser/ui/qml"
                # The Store: its program too, which has the pages compiled in and
                # does not look at those on the phone.
                (cd /src && CARGO_TARGET_DIR=/work/build-store QMAKE=/usr/lib/qt6/bin/qmake \
                    /usr/local/bin/cargo-aarch64 build --release --locked --manifest-path apps/reef/Cargo.toml)
                tr -d "\000" </work/build-store/release/libshipwright_reef.so | grep -aqF qml/sable/StorePage.qml ||
                    { echo "The Store was built without its pages" >&2; exit 1; }
                install -D -m 755 /work/build-store/release/libshipwright_reef.so /work/system/usr/bin/shipwright-reef
                mkdir -p /work/system/usr/share/shipwright-reef /work/system/usr/share/applications
                cp -rL /src/apps/reef/ui /work/system/usr/share/shipwright-reef/qml
                install -m 644 /src/apps/reef/shipwright-reef.desktop /work/system/usr/share/applications/
                install -D -m 644 /src/apps/radio/manifest.json /work/system/usr/share/marathon-apps/radio/manifest.json
                # What the assistant answers with, as its package builds it.
                (cd /src && CARGO_TARGET_DIR=/work/build-pilotd /usr/local/bin/cargo-aarch64 build \
                    --profile release-unwind --locked --manifest-path crates/Cargo.toml -p pilotd)
                install -D -m 755 /work/build-pilotd/release-unwind/pilotd /work/system/usr/bin/pilotd
                for daemon in marathon-radiod sable-maild marathon-davd marathon-medialibd marathon-audiod; do
                    install -D -m 755 "/work/build/crates/cargo/release/$daemon" "/work/system/usr/bin/$daemon"
                done
                # Keep existing mail activation names and data, but replace the daemon.
                ln -s sable-maild /work/system/usr/bin/marathon-maild
                install -D -m 644 /work/build/crates/marathon-maild.service /work/system/usr/lib/systemd/user/marathon-maild.service
                install -D -m 644 /work/build/crates/org.marathonos.Mail.service /work/system/usr/share/dbus-1/services/org.marathonos.Mail.service
                install -D -m 644 /work/build/crates/marathon-maild.service.json /work/system/usr/share/marathon-shell/services/marathon-maild.service.json
                install -D -m 755 /src/packaging/packages/marathon-shell/marathon-shell-session \
                    /work/system/usr/bin/marathon-shell-session
                # What downloads the assistant'"'"'s model and starts it.
                install -D -m 755 /src/packaging/packages/marathon-llm/run \
                    /work/system/usr/libexec/marathon-llm/run
                install -D -m 755 "$(find /work/build -name marathon-app-runner -type f | head -n 1)" \
                    /work/system/usr/bin/marathon-app-runner
                (cd /sable/sable/crates && CARGO_TARGET_DIR=/work/build-sabled \
                    /usr/local/bin/cargo-aarch64 build --release --locked -p sabled)
                install -D -m 755 /work/build-sabled/release/sabled /work/system/usr/bin/sabled
                sh /sable/sable/crates/sabled/data/install.sh /work/system
                sh /common/extras.sh /extras /work/system
                # Camera QR scanning needs the matching ZXing runtime.
                cmp -s /sysroot/usr/lib/libZXing.so.3 /work/system/usr/lib/libZXing.so.3 ||
                    { echo "Camera ZXing runtime missing or mismatched" >&2; exit 1; }
                cp -r /image/files/. /work/system/
            fi
            sed -n "s/^Version: //p" /sysroot/usr/lib/pkgconfig/Qt6Core.pc >/work/qt-version' sh "$version" "$profile"
    echo "== Built in $(($(date +%s) - start)) s: $bin"
    ls -l "$bin"
}

# One ssh connection for the whole run, so the password is asked once.
connect() {
    phone=$1
    control=$(mktemp -d)
    ssh_opts=(-o ControlMaster=auto -o "ControlPath=$control/s" -o ControlPersist=60 -o ConnectTimeout=20)
    trap 'ssh "${ssh_opts[@]}" -O exit "user@$phone" 2>/dev/null || true; rm -rf "$control"' EXIT
    # The phone hangs up on a password prompt left waiting, as after a build.
    until ssh "${ssh_opts[@]}" "user@$phone" true; do
        read -rp "No connection to $phone. Enter tries again, Ctrl+C stops. " || exit 1
    done
}

on_phone() {
    # shellcheck disable=SC2029 # callers quote what the phone is to expand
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

sum_of() {
    sha256sum "$1" | cut -d' ' -f1
}

make_image() {
    local avail version n=1 start
    mkdir -p "$images"
    avail=$(df -Pk "$images" | awk 'END { print $4 }')
    if [ "$avail" -lt 12000000 ]; then
        echo "The image needs 12 GB free in $images, which has $((avail / 1000000)) GB." >&2
        exit 1
    fi
    if [ ! -f "$images/$base" ]; then
        echo "== Downloading the Marathon release (1.7 GB, once)"
        curl -fL --retry 5 -C - -o "$images/$base.part" "$base_url"
        if [ "$(sum_of "$images/$base.part")" != "$base_sum" ]; then
            rm -f "$images/$base.part"
            echo "The download is damaged and was removed. Run this again." >&2
            exit 1
        fi
        mv "$images/$base.part" "$images/$base"
    fi
    if [ "$(sum_of "$images/$base")" != "$base_sum" ]; then
        echo "The cached Marathon base does not match the signed release; nothing was built." >&2
        exit 1
    fi
    build release
    [ ! -e "$work/android-auto" ] || sh "$common/image/android-auto/add.sh" "$work/system" "$work/downloads"

    # Newer than Marathon's, and than the images made today.
    while version=$(date +%y%m%d)$(printf %02d "$n") &&
        compgen -G "$images/zinwa-q25_*_$version.ext4.zst.sha256" >/dev/null; do
        n=$((n + 1))
    done
    start=$(date +%s)
    "$engine" run --rm "${as_user[@]}" -e HOME=/tmp \
        -e SABLE_RELEASE="$(cat "$root/sable/VERSION")" -v "$here/image:/image:ro" \
        -v "$common/image:/common:ro" -v "$work:/work" "$image" \
        sh /image/make-image.sh "/work/images/$base" /work/build/shell/marathon-shell-bin /work/system \
        "$(cat "$work/qt-version")" "$version" "$dpi" "$(git -C "$work/src" rev-parse --short HEAD)" /work/images
    # Only the newest is ever installed.
    find "$images" -name 'zinwa-q25_sableos_*.ext4.zst' ! -name "*_$version.*" -delete
    echo "== SableOS Native $(cat "$root/sable/VERSION"), build $version, for the Q25, made in $(($(date +%s) - start)) s:"
    ls -lh "$images"/zinwa-q25_sableos_*_"$version".ext4.zst
}

install_image() {
    local file name
    file=$(find "$images" -name 'zinwa-q25_sableos_*.ext4.zst' 2>/dev/null | sort -V | tail -n 1)
    [ -n "$file" ] && [ -f "$file.sha256" ] || { echo "There is no image yet: run $0 image" >&2; exit 1; }
    name=$(basename "$file")
    connect "$1"
    echo "== Copying $name to the phone ($(du -h "$file" | cut -f1); keep it awake)"
    on_phone "mkdir -p ~/.cache/sable && cat >~/.cache/sable/$name" <"$file"
    on_phone 'cat >/tmp/sable-install.sh' <"$here/image/install.sh"
    ssh -t "${ssh_opts[@]}" "user@$phone" "\$(command -v sudo || command -v doas) sh /tmp/sable-install.sh install \
        \$HOME/.cache/sable/$name $(cat "$file.sha256") $(cat "${file%.zst}.sha256")"
}

uninstall_image() {
    connect "$1"
    on_phone 'cat >/tmp/sable-install.sh' <"$here/image/install.sh"
    ssh -t "${ssh_opts[@]}" "user@$phone" "\$(command -v sudo || command -v doas) sh /tmp/sable-install.sh uninstall"
}

backlight() {
    case $2 in
    try) echo "The phone restarts with the PWM backlight. If the screen stays dark, restart it again: that undoes it." ;;
    keep | off) ;;
    *) usage; exit 2 ;;
    esac
    connect "$1"
    ssh -t "${ssh_opts[@]}" "user@$phone" "\$(command -v sudo || command -v doas) sh -c '
        /usr/libexec/marathon/sable-q25-backlight $2 || exit 1
        [ $2 = keep ] || systemd-run --quiet --on-active=3 systemctl reboot'"
    case $2 in
    try) echo "If the screen is right after the restart: $0 backlight $1 keep" ;;
    keep) echo "The PWM backlight stays on from now on." ;;
    off) echo "The phone restarts with the panel driver's own brightness." ;;
    esac
}

screenshots() {
    local phone_address=$1 folder=${2:-$HOME/sable-screenshots} there
    shift $(($# > 1 ? 2 : 1))
    [[ "$*" =~ ^[a-z\ -]*$ ]] || { usage; exit 2; }
    folder=$folder/$(date +%Y-%m-%d-%H%M)
    connect "$phone_address"
    there=$(on_phone 'mktemp -d /tmp/sable-screenshots.XXXXXX')
    on_phone "cat >$there.sh" <"$common/phone/screenshots.sh"
    echo "== Unlock the phone, plug it in and leave it alone. This takes several minutes."
    ssh -t "${ssh_opts[@]}" "user@$phone" "\$(command -v sudo || command -v doas) sh $there.sh $there '$*'"
    mkdir -p "$folder"
    on_phone "tar -C $there -c ." | tar -x -C "$folder"
    echo "== $(find "$folder" -name '*.png' | wc -l) pictures in $folder"
    echo "   private/ shows your own messages, people and places. Look at share/ too before you post it."
}

questions() {
    connect "$1"
    echo "== Leave the phone alone. This takes a few minutes; the first long answer is the slowest."
    on_phone "sh -s" <"$common/phone/questions.sh"
}

android_auto() {
    case $1 in
    on)
        mkdir -p "$work"
        touch "$work/android-auto"
        echo "Images made from now on have Google's Android Auto stub."
        ;;
    off)
        rm -f "$work/android-auto"
        echo "Images made from now on have nothing of Google's Android Auto."
        ;;
    *) usage; exit 2 ;;
    esac
}

google() {
    if [ "$1" = off ]; then
        rm -f "$work/google-client"
        echo "Images made from now on do not sign in to Google."
        return
    fi
    [ -f "$1" ] || { echo "There is no file $1" >&2; exit 1; }
    mkdir -p "$work"
    (umask 077 && python3 -c '
import json, sys
app = json.load(open(sys.argv[1])).get("installed")
if not app:
    sys.exit("This is not the file of a desktop app: make the client again as Desktop app")
print(app["client_id"], app["client_secret"], sep="\n")' "$1" >"$work/google-client.new")
    mv "$work/google-client.new" "$work/google-client"
    echo "Images made from now on can sign in to Google."
}

case "${1:-}" in
container)
    prepare
    "$engine" image ls "$image"
    ;;
build) build dev-fast ;;
image) make_image ;;
check) SABLE_CACHE=$work/ci-cache exec "$root/sable/scripts/build-marathon.sh" ;;
google)
    [ $# -eq 2 ] || { usage; exit 2; }
    google "$2"
    ;;
android-auto)
    [ $# -eq 2 ] || { usage; exit 2; }
    android_auto "$2"
    ;;
backlight)
    [ $# -eq 3 ] || { usage; exit 2; }
    backlight "$2" "$3"
    ;;
screenshots)
    [ $# -ge 2 ] || { usage; exit 2; }
    shift
    screenshots "$@"
    ;;
questions)
    [ $# -eq 2 ] || { usage; exit 2; }
    questions "$2"
    ;;
update | update-pulled)
    [ $# -eq 2 ] || { usage; exit 2; }
    # Started again after the pull, which may have changed this script.
    if [ "$1" = update ]; then
        git -C "$root" pull --ff-only && exec "$0" update-pulled "$2"
        exit 1
    fi
    make_image
    install_image "$2"
    ;;
deploy | revert | install | uninstall)
    [ $# -eq 2 ] || { usage; exit 2; }
    case $1 in
    deploy) deploy "$2" ;;
    install) install_image "$2" ;;
    uninstall) uninstall_image "$2" ;;
    revert)
        connect "$2"
        root_on_phone revert
        ;;
    esac
    ;;
*)
    usage
    exit 2
    ;;
esac
