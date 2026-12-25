#!/bin/bash
# Runs in the container of Containerfile: builds the Mesa in /src with Google's
# NDK in /ndk, and leaves the drivers in /out under their names in Android.
set -euo pipefail

bin=/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin
rm -rf /src/tools /src/output /out/*

echo "== The PC's compilers for the GPU's shaders"
meson setup /src/tools /src --buildtype=release --wrap-mode=nodownload \
    -Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dgles1=disabled -Dgles2=disabled -Dopengl=false \
    -Dgallium-drivers= -Dvulkan-drivers= -Dtools=panfrost -Dllvm=enabled -Dmesa-clc=enabled \
    -Dinstall-mesa-clc=true -Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true
ninja -C /src/tools ${JOBS:+-j "$JOBS"} src/compiler/clc/mesa_clc src/compiler/spirv/vtn_bindgen2 src/panfrost/clc/panfrost_compile
export PATH=/src/tools/src/compiler/clc:/src/tools/src/compiler/spirv:/src/tools/src/panfrost/clc:$PATH

# Android has its own libdrm. This stands in for it while linking.
mkdir -p /src/output/drm
nm -D --defined-only "$(find /usr/lib -name libdrm.so | head -1)" | sed -n 's/.* T \(drm[A-Za-z0-9_]*\).*/void \1(void) {}/p' \
    >/src/output/drm/drm.c
"$bin/aarch64-linux-android35-clang" -shared -Wl,-soname,libdrm.so -o /src/output/drm/libdrm.so /src/output/drm/drm.c
cat >/src/output/drm/libdrm.pc <<END
Name: libdrm
Description: Android's
Version: $(pkgconf --modversion libdrm)
Libs: -L/src/output/drm -ldrm
Cflags: -I/src/output/drm/include -I/src/output/drm/include/libdrm
END
mkdir /src/output/drm/include
cp -r /usr/include/libdrm /usr/include/xf86drm.h /usr/include/xf86drmMode.h /usr/include/libsync.h /src/output/drm/include/

cat >/src/output/android.cross <<END
[binaries]
c = '$bin/aarch64-linux-android35-clang'
cpp = ['$bin/aarch64-linux-android35-clang++', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']
ar = '$bin/llvm-ar'
strip = '$bin/llvm-strip'
c_ld = 'lld'
cpp_ld = 'lld'
pkg-config = 'pkgconf'

[properties]
pkg_config_libdir = '/src/output/drm'
needs_exe_wrapper = true

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
END

echo "== The drivers"
meson setup /src/output/build /src --cross-file /src/output/android.cross --prefix=/vendor --libdir=lib64 \
    --buildtype=release --strip --wrap-mode=nodownload \
    -Dplatforms=android -Dplatform-sdk-version=36 -Dandroid-stub=true -Dandroid-libbacktrace=disabled \
    -Dgallium-drivers=panfrost -Dvulkan-drivers= -Dllvm=disabled \
    -Dmesa-clc=system -Dprecomp-compiler=system -Dopengl=true -Dgles1=enabled -Dgles2=enabled -Dglx=disabled \
    -Degl=enabled -Degl-lib-suffix=_mesa -Dgles-lib-suffix=_mesa -Dgbm=enabled -Dgbm-backends-path=/vendor/lib64 \
    -Dexpat=disabled -Dxmlconfig=disabled -Dzstd=disabled -Dbuild-tests=false
meson compile -C /src/output/build ${JOBS:+-j "$JOBS"}
DESTDIR=/src/output/root meson install --no-rebuild -C /src/output/build >/dev/null

echo "== Under Android's names"
put() {
    local from
    from=$(find /src/output/root/vendor -name "$1" | head -1)
    [ -n "$from" ] || { echo "Mesa did not build $1" >&2; exit 1; }
    install -Dm644 "$(readlink -f "$from")" "/out/lib64/$2"
}
put libEGL_mesa.so egl/libEGL_mesa.so
put libGLESv1_CM_mesa.so egl/libGLESv1_CM_mesa.so
put libGLESv2_mesa.so egl/libGLESv2_mesa.so
put libgallium_dri.so libgallium_dri.so
put libgbm_mesa.so libgbm_mesa.so
put dri_gbm.so dri_gbm.so
find /out -type f
