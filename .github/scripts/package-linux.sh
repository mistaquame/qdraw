#!/bin/sh
set -eu

tag=$1
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
mkdir -p "$root/build/release"
asset="$root/build/release/qDraw-${tag#v}-linux-x86_64.AppImage"
work=$(mktemp -d)
compositor=
cleanup() {
    if [ -n "$compositor" ]; then
        kill "$compositor" 2>/dev/null || true
        wait "$compositor" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
cd "$work"

fetch_tool() {
    curl -fsSL --retry 3 "$1" -o "$2"
    printf '%s  %s\n' "$3" "$2" | sha256sum --check
    chmod +x "$2"
}
fetch_tool https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-x86_64.AppImage \
    linuxdeploy.AppImage c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d
fetch_tool https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
    appimagetool.AppImage ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0

cat > qdraw.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=qDraw
Comment=Infinite whiteboard
Exec=qdraw
Icon=qdraw
Categories=Graphics;
Terminal=false
EOF
cat > qdraw.svg <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
  <rect x="12" y="12" width="232" height="232" rx="48" fill="#25252d"/>
  <path d="M66 158c21 20 45 12 57-10s10-44 27-60c10-9 24-12 40-6" fill="none" stroke="#fff4e8" stroke-linecap="round" stroke-width="16"/>
  <circle cx="190" cy="82" r="13" fill="#edae77"/>
</svg>
EOF
desktop-file-validate qdraw.desktop
rsvg-convert qdraw.svg -o qdraw.png

# linuxdeploy's bundled strip predates the ELF RELR sections produced on Ubuntu 24.04.
NO_STRIP=1 ./linuxdeploy.AppImage --appimage-extract-and-run --appdir qDraw.AppDir \
    --executable "$root/qdraw" --desktop-file qdraw.desktop --icon-file qdraw.png
docs=qDraw.AppDir/usr/share/doc/qdraw
mkdir -p "$docs"
cp "$root/LICENSE" "$docs/LICENSE"
cp "$root/build/wayland/sdl-src/LICENSE.txt" "$docs/SDL-LICENSE.txt"
cp "$root"/build/wayland/cairo-src/COPYING* "$docs/"
ARCH=x86_64 VERSION="${tag#v}" ./appimagetool.AppImage --appimage-extract-and-run \
    --no-appstream qDraw.AppDir qDraw.AppImage

export XDG_RUNTIME_DIR="$work/runtime" WAYLAND_DISPLAY=qdraw-test
mkdir -m 700 "$XDG_RUNTIME_DIR"
weston --backend=headless-backend.so --use-pixman --socket="$WAYLAND_DISPLAY" --idle-time=0 > weston.log 2>&1 &
compositor=$!
for attempt in $(seq 1 50); do
    [ ! -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] || break
    sleep 0.1
done
if [ ! -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]; then
    cat weston.log
    exit 1
fi

status=0
WAYLAND_DEBUG=client timeout 10s ./qDraw.AppImage --appimage-extract-and-run > wayland.log 2>&1 || status=$?
if [ "$status" -ne 124 ] || ! grep -Eq 'wl_surface@[0-9]+\.attach\(wl_buffer@' wayland.log; then
    tail -80 wayland.log
    exit 1
fi
mv qDraw.AppImage "$asset"
