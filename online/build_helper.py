"""Freeze qDraw's online helper for the local operating system."""
import argparse
from pathlib import Path

import PyInstaller.__main__
import twisted

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--dest", type=Path, default=root / "online")
args = parser.parse_args()
work = root / "build" / "online-helper"
work.mkdir(parents=True, exist_ok=True)
# Twisted discovers TLS endpoints by scanning the plugin directory at runtime.
plugin = Path(twisted.__file__).parent / "plugins" / "twisted_core.py"
PyInstaller.__main__.run([
    "--noconfirm", "--onedir", "--name", "qdraw-online",
    "--distpath", str(args.dest.resolve()), "--workpath", str(work),
    "--specpath", str(work), "--log-level", "WARN",
    "--hidden-import", "twisted.plugins.twisted_core",
    "--add-data", f"{plugin.parent.parent / '__init__.py'}:twisted",
    "--add-data", f"{plugin.parent / '__init__.py'}:twisted/plugins",
    "--add-data", f"{plugin}:twisted/plugins",
    "--collect-submodules", "noise", "--copy-metadata", "magic-wormhole",
    "--exclude-module", "_nvx_utf8validator", "--exclude-module", "_nvx_xormasker",
    "--exclude-module", "autobahn.nvx",
    str(root / "online" / "wormhole_bridge.py"),
])
