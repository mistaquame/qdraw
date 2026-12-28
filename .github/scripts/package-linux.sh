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
cp "$root/assets/qdraw.svg" qdraw.svg
cp "$root/assets/qdraw.png" qdraw.png
desktop-file-validate qdraw.desktop

# linuxdeploy's bundled strip predates the ELF RELR sections produced on Ubuntu 24.04.
NO_STRIP=1 ./linuxdeploy.AppImage --appimage-extract-and-run --appdir qDraw.AppDir \
    --executable "$root/qdraw" --desktop-file qdraw.desktop --icon-file qdraw.png
bin=qDraw.AppDir/usr/bin
mv "$bin/qdraw" "$bin/qdraw-bin"
python3 -m venv online-env
online-env/bin/python -m pip install -r "$root/online/requirements.txt" 'pyinstaller>=6.15,<7'
online-env/bin/python "$root/online/build_helper.py" --dest "$bin/online"
"$bin/online/qdraw-online/qdraw-online" --help
cp "$root/updater/update.py" "$bin/update.py"
printf '%s\n' "$tag" > "$bin/version"
cat > "$bin/qdraw" <<'EOF'
#!/bin/sh
bin="$(dirname "$(readlink -f "$0")")"
if [ -z "${QDRAW_NO_UPDATE:-}" ] && command -v python3 >/dev/null; then
    python3 -I - "$(cat "$bin/version")" < "$bin/update.py" >/dev/null 2>&1 &
fi
exec "$bin/qdraw-bin" "$@"
EOF
chmod +x "$bin/qdraw"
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
QDRAW_NO_UPDATE=1 WAYLAND_DEBUG=client timeout 10s ./qDraw.AppImage --appimage-extract-and-run > wayland.log 2>&1 || status=$?
if [ "$status" -ne 124 ] || ! grep -Eq 'wl_surface@[0-9]+\.attach\(wl_buffer@' wayland.log; then
    tail -80 wayland.log
    exit 1
fi
mv qDraw.AppImage "$asset"
