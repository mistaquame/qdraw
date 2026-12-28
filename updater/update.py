"""Run from the Linux AppImage launcher with the packaged release tag."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
from urllib.request import urlopen

REPO = "mistaquame/qdraw"


def version(tag):
    if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        return tuple(map(int, tag[1:].split(".")))


def update(path, current):
    if not version(current) or not path.is_file():
        return
    original = path.stat()
    with urlopen(f"https://api.github.com/repos/{REPO}/releases/latest", timeout=10) as response:
        release = json.load(response)
    tag = release["tag_name"]
    if not version(tag) or version(tag) <= version(current):
        return
    name = f"qDraw-{tag[1:]}-linux-x86_64.AppImage"
    asset = next(a for a in release["assets"] if a["name"] == name)
    url = f"https://github.com/{REPO}/releases/download/{tag}/{name}"
    with tempfile.TemporaryDirectory(dir=path.parent) as stage:
        new = Path(stage) / name
        with urlopen(url, timeout=30) as response, new.open("wb") as out:
            shutil.copyfileobj(response, out)
        digest = hashlib.sha256()
        with new.open("rb") as file:
            for chunk in iter(lambda: file.read(1048576), b""):
                digest.update(chunk)
        if "sha256:" + digest.hexdigest() != asset["digest"]:
            raise ValueError("qDraw download failed verification")
        new.chmod(original.st_mode & 0o777)
        if os.path.samestat(original, path.stat()):
            new.replace(path)


if __name__ == "__main__":
    update(Path(os.environ["APPIMAGE"]), sys.argv[1])
