#!/bin/sh
# Builds sable-q25-backlight.ko for the image's kernel, 7.0.0-q25.
#   build.sh LINUX_SOURCE    a clean tree of Linux v7.0
# The kernel has neither module versions nor signatures, so its release name
# and configuration are what must match; LINUX_SOURCE takes Marathon's. The
# result is kept in image/backlight, as a full kernel tree is a large download.
set -eu
linux=$(cd "$1" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
config=$here/../../../../packaging/packages/linux-zinwa-q25/config-zinwa-q25.aarch64
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cp "$config" "$linux/.config"
make -s -C "$linux" ARCH=arm64 LLVM=1 olddefconfig
make -s -C "$linux" ARCH=arm64 LLVM=1 -j"$(nproc)" modules_prepare
cp "$here/Kbuild" "$here/sable-q25-backlight.c" "$out/"
make -C "$linux" ARCH=arm64 LLVM=1 M="$out" KBUILD_MODPOST_WARN=1 modules
# A changed tree adds to the release name, and the phone then refuses the module.
grep -aq 'vermagic=7\.0\.0-q25 ' "$out/sable-q25-backlight.ko" || {
	echo "built for another kernel release; is LINUX_SOURCE a clean v7.0?" >&2
	exit 1
}
llvm-strip --strip-debug "$out/sable-q25-backlight.ko" -o "$out/stripped.ko"
mv "$out/stripped.ko" "$here/../image/backlight/sable-q25-backlight.ko"
