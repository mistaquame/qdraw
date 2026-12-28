import hashlib
from io import BytesIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import update


class UpdateTest(unittest.TestCase):
    def test_release(self):
        asset = {"name": "qDraw-0.10.0-linux-x86_64.AppImage", "digest": "bad"}
        release = {"tag_name": "v0.10.0", "assets": [asset]}

        def fetch(url, timeout):
            if url.endswith("/latest"):
                return BytesIO(json.dumps(release).encode())
            self.assertTrue(url.endswith("/v0.10.0/" + asset["name"]))
            return BytesIO(b"new")

        with tempfile.TemporaryDirectory() as folder, patch.object(update, "urlopen", fetch):
            app = Path(folder) / "my board app"
            app.write_bytes(b"old")
            app.chmod(0o755)
            with self.assertRaises(ValueError):
                update.update(app, "v0.9.0")
            asset["digest"] = "sha256:" + hashlib.sha256(b"new").hexdigest()
            for current in ("v0.10.0", "v1.0.0", "v0.9.0-beta"):
                update.update(app, current)
                self.assertEqual(app.read_bytes(), b"old")
            update.update(app, "v0.9.0")
            self.assertEqual(app.read_bytes(), b"new")
            self.assertEqual(app.stat().st_mode & 0o777, 0o755)
            self.assertEqual(list(Path(folder).iterdir()), [app])
