#!/bin/bash
# Runs in the container of Containerfile: builds the ModemManager in /src with
# Serlk's plugin for the Titan 2's modem, and his small services beside it from
# /tools, and leaves what the image takes of them in /out.
set -euo pipefail

rm -rf /src/output /out/*
/tools/mm-titan2/apply.sh /src
for change in /modem/plugin/*.patch; do
    patch -d /src -p1 <"$change"
done
meson setup /src/output /src --cross-file /modem/arm64.cross \
    --prefix=/usr --sbindir=sbin --libdir=lib --sysconfdir=/etc --localstatedir=/var --buildtype=release \
    --wrap-mode=nodownload -Dsystemdsystemunitdir=/usr/lib/systemd/system \
    -Dudevdir=/usr/lib/udev -Ddbus_policy_dir=/usr/share/dbus-1/system.d \
    -Dpolkit=permissive -Dsystemd_journal=false -Dsystemd_suspend_resume=true \
    -Dat_command_via_dbus=true -Dgtk_doc=false -Dintrospection=false -Dvapi=false -Dbash_completion=false -Dman=false -Dtests=false -Dexamples=false \
    -Dauto_features=disabled -Dplugin_generic=enabled -Dplugin_mtk_ccci=enabled
meson compile -C /src/output ${JOBS:+-j "$JOBS"}
DESTDIR=/src/output/root meson install --no-rebuild -C /src/output >/dev/null

mkdir -p /out/usr/bin /out/usr/lib/udev/rules.d /out/usr/lib/ModemManager
cp /src/output/root/usr/sbin/ModemManager /out/usr/bin/
cp /src/output/root/usr/lib/ModemManager/*.so /out/usr/lib/ModemManager/
cp /src/output/root/usr/lib/udev/rules.d/77-mm-mtk-ccci.rules /out/usr/lib/udev/rules.d/

cross="clang --target=aarch64-alpine-linux-musl --sysroot=/arm64 -fuse-ld=lld -rtlib=libgcc"
for tool in ccci-fsd ccci-rpcd speechd; do
    cp -r "/tools/$tool" /tmp/
    make -C "/tmp/$tool" CC="$cross" BIN="t2-$tool"
    cp "/tmp/$tool/t2-$tool" /out/usr/bin/
done
# The factory's calibration of the sensors, which their hub forgets.
cp -r /tools/sensors /tmp/
make -C /tmp/sensors CC="$cross"
cp /tmp/sensors/t2-sensors-cali /out/usr/bin/
find /out -type f \( -name '*.so' -o -path '*/bin/*' \) -exec llvm-strip --strip-unneeded {} +
