# qDraw

qDraw is a standalone infinite whiteboard written in Blood. It opens and saves its own versioned `.qdraw` boards. You can draw with the pen or shape tools, move and resize selections, group objects, add text and images, and export a page to PNG or SVG.

## Linux x86-64

qDraw requires a Wayland session on Linux. Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25), Clang 16 or newer, a C compiler, CMake, Meson, Ninja, pkg-config, and curl. Development packages on Fedora are `dbus-devel`, `wayland-devel`, `libxkbcommon-devel`, `pixman-devel`, `fontconfig-devel`, `freetype-devel`, `libpng-devel`, and `zlib-ng-compat-devel`.

From the directory containing `package.blood`, run:

```sh
./build-linux.sh
./qdraw
```

The build script verifies and builds [SDL](https://github.com/libsdl-org/SDL/tree/1f7849bc686f1cb29a8e9c228c37a7f300927ede) with the Wayland shared-memory backend and [Cairo](https://cairographics.org/) with its image backend. Both are linked from local static archives built with their X11 backends disabled. Later builds reuse those archives. Open, Save, and Export use the desktop’s XDG FileChooser portal, so the session needs a portal backend that provides file dialogs. You can pass a board path as the first argument.

## Windows x64

Install the native [Blood 0.0.25 toolchain](https://github.com/anomalyco/blood/releases/tag/v0.0.25) and follow its [Windows toolchain setup](https://github.com/anomalyco/blood/blob/v0.0.25/docs/windows-bootstrap.md) for Clang, LLD, the Windows SDK, and Visual Studio Build Tools. Install [vcpkg](https://learn.microsoft.com/en-us/vcpkg/get_started/get-started) and set `VCPKG_ROOT` to its directory.

Open PowerShell from the x64 Native Tools prompt, navigate to this package, and run:

```powershell
& "$env:VCPKG_ROOT\vcpkg.exe" install sdl3:x64-windows cairo:x64-windows
$deps = "$env:VCPKG_ROOT\installed\x64-windows"
$env:LIB = "$deps\lib;$env:LIB"
$env:PATH = "$deps\bin;$env:PATH"
blood pkg fetch
blood build -o .\qdraw.exe
.\qdraw.exe
```

To launch outside that shell, put the DLLs from the vcpkg `bin` directory next to `qdraw.exe` or keep that directory on your user PATH. The Windows build and tablet input need testing on Windows hardware.

## Automatic updates

Download the [latest stable release](https://github.com/mistaquame/qdraw/releases/latest). Stable packages check GitHub in the background on launch and verify the download against the release’s SHA-256 digest. Set `QDRAW_NO_UPDATE=1` to skip checks. Source builds and prereleases skip them automatically.

- **Windows** — Run `qDraw-Setup.exe` once. It installs into `%LOCALAPPDATA%\Programs\qDraw` and creates a Start Menu shortcut. The native launcher starts the editor before checking for updates. After all windows close, it runs a verified installer silently. The next launch removes the downloaded installer. Use Windows Settings to uninstall. Existing ZIP users need to run the installer once.
- **Linux** — Requires Python 3 and a writable AppImage directory. The updater replaces the AppImage in place, keeping its filename. Restart after the download completes to use the update.

To build the Windows installer, install NSIS 3 and run `.github/scripts/package-windows.ps1 -Tag v0.1.5` from PowerShell 7 with the desired release tag. Publish both `qDraw-Setup.exe` and `windows.txt` from `build/release` together. The release workflow does this for tagged builds.

## Online multiplayer

1. Open a board, click **Online** (Ctrl+M), then **Host board**.
2. Choose **Copy invite** and send the code privately to one friend. Keep the host window open.
3. Your friend opens qDraw, saves any unsaved board, clicks **Online**, pastes the code and chooses **Join**.
4. To add another friend, open **Invite** and copy the next code. The host can have up to eight guests.

Each code pairs two qDraw clients once. A mistyped code can consume the invitation. Ask the host for the next one if that happens. Guests can **Leave** and the host can choose **Invite** and then **Stop hosting**. Each editor keeps a local copy to save.

qDraw uses [Magic Wormhole](https://magic-wormhole.readthedocs.io/en/latest/introduction.html) for pairing and encrypted streams. Both computers contact its public mailbox and try a direct connection. When needed they automatically use the public transit relay. The other player can learn your IP address. Anyone who redeems the code can edit the board.

Completed edits sync across the session. Zoom, pan and page navigation are personal. Shared boards are limited to 16 MiB. Concurrent additions can merge. A conflicting edit disconnects the guest with their local copy. Receiving someone else's edit clears local undo history.

Packaged builds include the online helper. For a source build, install its dependencies with `python -m pip install -r online/requirements.txt` in a Python 3.11+ environment and start qDraw from that environment. To bundle the helper alongside the editor, install PyInstaller 6 and run `python online/build_helper.py`.

## Controls

| Task | Control |
|---|---|
| Draw | Pick a tool in the sidebar and drag. Hold Shift to constrain a shape or line. |
| Pan and zoom | Hold Space and drag, or use the Hand tool. Scroll to zoom around the pointer. |
| Select | Press V. Click or drag a selection box. Shift-click to toggle an item. |
| Transform | Drag selected objects to move them. Drag the bottom-right handle to resize, or use Rotate. |
| Edit text | Double-click a text item with Select. Shift+Enter adds a line. |
| Group and layer | Use the controls below the selection, or Ctrl+G to group and Ctrl+Shift+G to ungroup. |
| Copy, paste and undo | Ctrl+C, Ctrl+V, Ctrl+Z and Ctrl+Shift+Z. Ctrl+V also pastes an image from the system clipboard. |
| Open and save | Ctrl+O or Ctrl+S opens the system file picker. |
| Add images | Use Image and enter a path, or drop an image file onto the canvas. |
| Export | Choose a destination in the system file picker. Use `.svg` for SVG or `.png` for PNG. |
| Pages | Use the footer buttons to navigate, add a page, or click a page name to rename it. |

Drawing pressure uses SDL pen events when the OS and tablet driver provide them. Mouse strokes use simulated pressure.

## License

GPL-3.0-or-later. The existing drawing model was started as a Blood port of parts of [KDE Drawy](https://invent.kde.org/graphics/drawy).
