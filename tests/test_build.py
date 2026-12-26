import os
import stat
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import build


class BuildTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.root = Path(cls.tmp.name)
        with zipfile.ZipFile(build.build()) as z:
            cls.names = z.namelist()
            z.extractall(cls.root)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_only_wuji_folders(self):
        self.assertEqual({"/".join(n.split("/")[:1]) for n in self.names}, {"wuji", "documents"})
        self.assertEqual([n for n in self.names if n.startswith("documents")], ["documents/vuchy.sh"])
        self.assertNotIn(b"\r", (self.root / "documents/vuchy.sh").read_bytes())
        self.assertIn(b"\n# Icon: data:image/png;base64,iVBOR", (self.root / "documents/vuchy.sh").read_bytes())

    def test_plugins(self):
        self.assertEqual({p.name for p in (self.root / "wuji/plugins").iterdir()},
                         build.KEEP_PLUGINS | {"wuji.koplugin"})

    def test_update_keeps_user_data(self):
        self.assertFalse([n for n in self.names if n.startswith(("wuji/settings", "wuji/wuji/"))])

    def test_launcher(self):
        script = self.root / "wuji/koreader.sh"
        subprocess.run(["sh", "-n", script], check=True)
        fake = self.root / "bin"
        fake.mkdir()
        for name, body in {"pidof": "exit 0", "cp": "echo COPIED"}.items():
            f = fake / name
            f.write_text("#!/bin/sh\n" + body + "\n")
            f.chmod(f.stat().st_mode | stat.S_IXUSR)
        r = subprocess.run(["sh", script, "--asap"], capture_output=True, text=True,
                           env={**os.environ, "PATH": f"{fake}:{os.environ['PATH']}"})
        self.assertEqual((r.returncode, "COPIED" in r.stdout), (0, False), r.stdout + r.stderr)

    def test_changed_release_fails_loudly(self):
        with self.assertRaises(SystemExit) as e:
            build.customize(self.root / "wuji")
        self.assertIn("reader.lua", str(e.exception))


if __name__ == "__main__":
    unittest.main()
