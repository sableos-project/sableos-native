#!/usr/bin/env bash
# Rebuild the original PWM module against the exact Marathon r98 kernel.
# Run on the build host; no phone access or host package installation.
set +e
here=$(cd "$(dirname "$0")" && pwd) || exit 1
repo=$(cd "$here/../../../.." && pwd) || exit 1
stop() { echo "STOP: $*" >&2; exit 1; }
[ "$(git -C "$repo" branch --show-current)" = feat/q25-camera-d02 ] || stop "wrong camera branch"
command -v docker >/dev/null || stop "Docker is required"
docker image inspect sable-q25-shell >/dev/null || stop "existing Q25 build container is unavailable"
base="${SABLE_WORK:-$HOME/.cache/sable-q25}/images/zinwa-q25_marathon_edge_26122801.ext4.zst"
[ -s "$base" ] || stop "pinned Marathon base missing"
printf '%s  %s\n' 8f26796aab3e06f6a2a329ea1b9f770064c1ea841b34cb54bb29823e93335617 "$base" | sha256sum -c - || stop "base digest mismatch"
# The source must be the owner's original PWM implementation.
[ "$(git hash-object "$here/sable-q25-backlight.c")" = b9bc31624ee8720e5512e078d130a805c380ad00 ] || stop "original PWM source changed"
cache="${SABLE_PWM_WORK:-$HOME/.cache/sable-q25-pwm-r98}"
mkdir -p "$cache/downloads" || stop "cache unavailable"
work=$(mktemp -d "$cache/build.XXXXXXXX") || stop "cannot allocate build directory"
mkdir "$work/inputs" || stop "input directory"
available=$(df -Pk "$cache" | awk 'END {print $4}')
[ "$available" -ge 25000000 ] || stop "need at least 25 GB free for isolated kernel build"
fetch() {
    local url=$1 name=$2
    [ -s "$cache/downloads/$name" ] && return 0
    curl -fL --retry 3 -C - "$url" -o "$cache/downloads/$name.part" || return 1
    mv "$cache/downloads/$name.part" "$cache/downloads/$name"
}
commit=96305a5515cf96d1d1b66adb014d8d3689f284bf
kernel=978b8b672d68e43b08c891132b974255489889aa
fetch "https://codeload.github.com/patrickjquinn/Marathon-Shell/tar.gz/$commit" marathon-r98.tar.gz || stop "upstream recipe download failed"
python3 "$here/extract-r98-inputs.py" "$here/r98-inputs.json" "$cache/downloads/marathon-r98.tar.gz" "$work/inputs" || stop "recipe checksum verification failed"
fetch "https://gitlab.nura.eco/ellyq/mtk_g99-mainline/-/archive/$kernel/mtk_g99-mainline-$kernel.tar.gz" kernel.tar.gz || stop "kernel source download failed"
printf '%s  %s\n' 9183fc331fc7d6e19bde84f932a8be7d239b35cc6d7cca5d067e17d248bf6c2035be46e615d44401f21d59979c3d72d7a602ff1110dc4f0eaf8939f6ecde6480 "$cache/downloads/kernel.tar.gz" | sha512sum -c - || stop "kernel source digest mismatch"
echo "Build work: $work"
# Separate container tag: never modify the existing application build image.
docker build -t sable-q25-pwm-r98 -f - "$work/inputs" <<'DOCKER' || stop "kernel container build failed"
FROM sable-q25-shell
USER root
RUN apk add --no-cache bison flex elfutils-dev kmod linux-headers openssl-dev pahole patch perl zstd bc grep gzip openssl findutils
RUN printf 'xxIKCFG_ST\n' | grep -abo 'IKCFG_ST' | grep -qx '2:IKCFG_ST'
DOCKER
jobs=${JOBS:-8}
[[ $jobs =~ ^[1-9][0-9]?$ ]] || stop "invalid JOBS"
LOG="$work/build.log"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/work -e JOBS="$jobs" \
    -v "$work:/work" -v "$work/inputs:/inputs:ro" -v "$cache/downloads:/downloads:ro" \
    -v "$here:/recipes:ro" -v "$here/../image/backlight:/verify:ro" \
    -v "$base:/base/base.ext4.zst:ro" sable-q25-pwm-r98 sh /recipes/build-r98-in-container.sh 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
echo "Kernel build exit code: $rc"
echo "Kernel build log: $LOG"
[ "$rc" = 0 ] || stop "PWM ABI build failed; no repository binary replaced"
python3 "$here/../image/backlight/verify-pwm.py" verify "$work/sable-q25-backlight.ko" "$work/reference.ko.zst" "$work/pwm-r98.json" || stop "final PWM ABI verification failed"
cp "$work/sable-q25-backlight.ko" "$here/../image/backlight/sable-q25-backlight.ko" || stop "module copy failed"
cp "$work/pwm-r98.json" "$here/../image/backlight/pwm-r98.json" || stop "receipt copy failed"
echo "PASS: rebuilt original PWM and recorded r98 provenance; no phone install"
