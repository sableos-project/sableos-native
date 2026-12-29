#!/bin/sh
# Runs in an isolated Docker container with the source tree mounted read-only.
set -eu
export LC_ALL=C ARCH=arm64 LLVM=1
export KBUILD_BUILD_TIMESTAMP='Mon Dec 28 11:50:45 UTC 2026'
export KBUILD_BUILD_USER=root KBUILD_BUILD_HOST=runnervm0bzw9
die() { echo "STOP: $*" >&2; exit 1; }
clang --version | head -1
ld.lld --version
clang --version | head -1 | grep -Eq 'clang version 23\.1\.8([[:space:]]|$)' || die "r98 needs clang 23.1.8"
ld.lld --version | grep -Eq '23\.1\.8([[:space:]]|$)' || die "r98 needs LLD 23.1.8"
ref=/work/reference.ko.zst
root=/work/base.ext4
zstd -q -d --sparse /base/base.ext4.zst -o "$root"
debugfs -R "dump /usr/lib/modules/7.0.0-q25/kernel/drivers/media/i2c/s5kjn1.ko.zst $ref" "$root"
echo "7240f363fd55f257c106473624869fab33b45e83f15e552169f1545657f15a70  $ref" | sha256sum -c -
# Read the exact built config from the pinned kernel, not a generic v7.0 config.
debugfs -R 'dump /usr/lib/modules/7.0.0-q25/vmlinuz /work/kernel.bin' "$root" || true
if [ ! -s /work/kernel.bin ]; then
    debugfs -R 'dump /boot/linux.efi /work/kernel.bin' "$root"
fi
[ -s /work/kernel.bin ] || die "cannot extract the r98 kernel"
rm "$root"
mkdir /work/linux /work/module
tar -xzf /downloads/kernel.tar.gz --strip-components=1 -C /work/linux
while IFS= read -r patch_name; do
    patch --batch --forward --fuzz=0 -d /work/linux -p1 < "/inputs/$patch_name"
done < /inputs/series
cd /work/linux
# extract-ikconfig handles the embedded kernel config; no phone login needed.
sh scripts/extract-ikconfig /work/kernel.bin > /work/installed.config ||
    die "could not extract exact r98 kernel config"
[ -s /work/installed.config ] || die "empty r98 kernel config"
cp /work/installed.config .config
# Use the configuration-qualified compiler environment.
kmake() {
    make CC=clang RUSTC=/nonexistent/rustc \
        "USERCFLAGS=--target=aarch64-alpine-linux-musl --sysroot=/sysroot" \
        "USERLDFLAGS=-fuse-ld=lld" "$@"
}

kmake olddefconfig
# Compiler feature/config drift is a real ABI risk. Ignore only comments and order.
grep -E '^CONFIG_|^# CONFIG_.* is not set$' /work/installed.config | sort > /work/installed-options
grep -E '^CONFIG_|^# CONFIG_.* is not set$' .config | sort > /work/built-options
diff -u /work/installed-options /work/built-options || die "built kernel config differs from the installed r98 config"
[ "$(kmake -s kernelrelease)" = 7.0.0-q25 ] || die "kernel release mismatch"
kmake -j"${JOBS:-4}" Image modules
[ -s Module.symvers ] || die "full kernel symbol table is missing"
cp /recipes/Kbuild /recipes/sable-q25-backlight.c /work/module/
kmake M=/work/module modules
llvm-strip --strip-debug /work/module/sable-q25-backlight.ko -o /work/sable-q25-backlight.ko
python3 /verify/verify-pwm.py create /work/sable-q25-backlight.ko "$ref" /work/pwm-r98.json /work/installed.config /recipes/sable-q25-backlight.c
echo "PASS: strict r98 build; module is not yet physically qualified"
