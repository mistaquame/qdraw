#!/bin/sh
set -eu

cd "$(dirname "$0")"
native="$PWD/build/wayland"
mkdir -p "$native/lib"

sdl_commit=1f7849bc686f1cb29a8e9c228c37a7f300927ede
cairo_version=1.18.4
cores=$(getconf _NPROCESSORS_ONLN)
if [ "$cores" -gt 8 ]; then cores=8; fi
jobs=${QDRAW_BUILD_JOBS:-$cores}

fetch() {
    url=$1
    archive=$2
    checksum=$3
    if [ ! -f "$archive" ]; then
        curl --fail --location --retry 2 "$url" --output "$archive.part"
        printf '%s  %s\n' "$checksum" "$archive.part" | sha256sum --check
        mv "$archive.part" "$archive"
    else
        printf '%s  %s\n' "$checksum" "$archive" | sha256sum --check
    fi
}

# This SDL revision has a Wayland shared-memory framebuffer. It requires no EGL or Vulkan loader.
if [ ! -f "$native/lib/libqdraw-wayland-portal-sdl3.a" ]; then
    pkg-config --exists dbus-1
    fetch "https://codeload.github.com/libsdl-org/SDL/tar.gz/$sdl_commit" "$native/sdl.tar.gz" \
        e711f5e7fdb52e8ad10b47e37d9bbc575fdd2577c48e29f6f1e32d04b19855b5
    mkdir -p "$native/sdl-src"
    tar -xf "$native/sdl.tar.gz" -C "$native/sdl-src" --strip-components=1
    cmake -S "$native/sdl-src" -B "$native/sdl-build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_TEST_LIBRARY=OFF \
        -DSDL_X11=OFF -DSDL_WAYLAND=ON -DSDL_WAYLAND_SHARED=OFF -DSDL_WAYLAND_LIBDECOR=OFF \
        -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_GPU=OFF \
        -DSDL_KMSDRM=OFF -DSDL_OFFSCREEN=OFF -DSDL_DUMMYVIDEO=OFF \
        -DSDL_AUDIO=OFF -DSDL_CAMERA=OFF -DSDL_DBUS=ON -DSDL_IBUS=OFF
    cmake --build "$native/sdl-build" --target SDL3-static --parallel "$jobs"
    cp "$native/sdl-build/libSDL3.a" "$native/lib/sdl.a.part"
    mv "$native/lib/sdl.a.part" "$native/lib/libqdraw-wayland-portal-sdl3.a"
fi

if [ ! -f "$native/lib/libqdraw-image-cairo.a" ]; then
    fetch "https://cairographics.org/releases/cairo-$cairo_version.tar.xz" "$native/cairo.tar.xz" \
        445ed8208a6e4823de1226a74ca319d3600e83f6369f99b14265006599c32ccb
    mkdir -p "$native/cairo-src"
    tar -xf "$native/cairo.tar.xz" -C "$native/cairo-src" --strip-components=1
    meson setup "$native/cairo-build" "$native/cairo-src" --buildtype=release --default-library=static \
        -Dxlib=disabled -Dxcb=disabled -Dxlib-xcb=disabled -Dtests=disabled -Dglib=disabled \
        -Dsymbol-lookup=disabled -Dspectre=disabled -Dfontconfig=enabled -Dfreetype=enabled \
        -Dpng=enabled -Dzlib=enabled
    meson compile -C "$native/cairo-build" -j "$jobs" cairo
    cp "$native/cairo-build/src/libcairo.a" "$native/lib/cairo.a.part"
    mv "$native/lib/cairo.a.part" "$native/lib/libqdraw-image-cairo.a"
fi

blood pkg fetch
blood build -o ./qdraw
