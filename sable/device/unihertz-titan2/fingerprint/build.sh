#!/bin/bash
# Runs in the container of Containerfile: builds the loader for Android's
# libraries in /loader and Serlk's services for the sensor in /source, with his
# shared parts from /runtime, and leaves what the image takes of them in /out.
set -euo pipefail

rm -rf /out/*
meson setup /tmp/loader /loader --cross-file /modem/arm64.cross --cross-file /fingerprint/cpp.cross \
    --prefix=/usr --libdir=lib --sysconfdir=/etc --buildtype=release
meson compile -C /tmp/loader ${JOBS:+-j "$JOBS"}
mkdir -p /tmp/libraries /out/usr/bin /out/usr/lib /out/usr/share/bionic_translation/cfg.d
for library in dl_bio c_bio pthread_bio stdc++_bio vendor_bio; do
    # By the name that programs ask for.
    cp -L "/tmp/loader/lib$library.so.0" /out/usr/lib/
    ln -sf "/out/usr/lib/lib$library.so.0" "/tmp/libraries/lib$library.so"
done
cp /loader/cfg.d/bionic_translation.cfg /runtime/titan2-vendor.cfg /out/usr/share/bionic_translation/cfg.d/

cross="clang --target=aarch64-alpine-linux-musl --sysroot=/arm64 -fuse-ld=lld -rtlib=libgcc -L/tmp/libraries"
cp -r /runtime /tmp/runtime
make -C /tmp/runtime CC="$cross"
cp -r /source /tmp/source
make -C /tmp/source CC="$cross" VENDOR_RUNTIME=/tmp/runtime \
    DBUS_CFLAGS="-I/arm64/usr/include/dbus-1.0 -I/arm64/usr/lib/dbus-1.0/include" DBUS_LIBS=-ldbus-1 \
    t2-fpd t2-fp t2-fprintd t2-fpctl
cp /tmp/runtime/{t2-propd,t2-logd,t2-vendor-setup} /tmp/source/{t2-fpd,t2-fp,t2-fprintd,t2-fpctl} /out/usr/bin/
install -D -m 644 /source/dbus/t2-fprintd.conf /out/usr/share/dbus-1/system.d/t2-fprintd.conf
install -D -m 644 /source/files/vendor-files.txt /out/usr/share/titan2-vendor-runtime/files.d/fingerprint.txt
for list in /runtime/props.d/00-base.props /source/files/fingerprint.props; do
    install -D -m 644 "$list" "/out/usr/share/titan2-vendor-runtime/props.d/${list##*/}"
done
find /out/usr/lib /out/usr/bin -type f ! -name t2-vendor-setup -exec llvm-strip --strip-unneeded {} +
