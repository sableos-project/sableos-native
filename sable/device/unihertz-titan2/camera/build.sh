#!/bin/bash
# Runs in the container of Containerfile: builds the libcamera in /src and
# leaves what the image takes of it in /out.
set -euo pipefail

rm -rf /src/output /out/*
meson setup /src/output /src --cross-file /camera/arm64.cross \
    --prefix=/usr --libdir=lib --sysconfdir=/etc --localstatedir=/var \
    --buildtype=release --wrap-mode=nodownload \
    -Dpipelines=simple,uvcvideo -Dipas=softisp -Dsoftisp-gpu=enabled -Dcam=enabled \
    -Dgstreamer=disabled -Dv4l2=disabled -Dandroid=disabled -Dqcam=disabled -Dpycamera=disabled \
    -Dlc-compliance=disabled -Dtracing=disabled -Ddocumentation=disabled -Dtest=false \
    -Dapps-output-dng=disabled -Dcam-output-kms=disabled -Dcam-output-sdl2=disabled \
    -Dcam-jpeg=disabled -Dlibdw=disabled -Dwerror=false
meson compile -C /src/output ${JOBS:+-j "$JOBS"}
DESTDIR=/src/output/root meson install --no-rebuild -C /src/output >/dev/null

cd /src/output/root
mkdir -p /out/usr/bin /out/usr/lib/libcamera/ipa
cp -P usr/lib/libcamera*.so.* /out/usr/lib/
cp usr/bin/cam /out/usr/bin/
cp usr/lib/libcamera/ipa/ipa_softisp.so /out/usr/lib/libcamera/ipa/
find /out -type f -exec llvm-strip --strip-unneeded {} +
# libcamera only takes a module into the app itself with this library's signature.
/src/src/ipa/ipa-sign.sh /src/output/src/ipa-priv-key.pem \
    /out/usr/lib/libcamera/ipa/ipa_softisp.so /out/usr/lib/libcamera/ipa/ipa_softisp.so.sign
