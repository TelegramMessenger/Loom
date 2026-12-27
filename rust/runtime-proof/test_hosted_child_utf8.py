import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest


HOSTED = Path(__file__).resolve().with_name("hosted_child.py")
PICTURE = (
    'import struct, sys\n'
    'scale = int(sys.argv[-1])\n'
    'width, height = 2 * scale, scale\n'
    'rgba = bytes([255, 12, 128, 128, 255, 1, 3, 255]) * (width * height // 2)\n'
    'sys.stdout.buffer.write(struct.pack("<4sIIII", b"LPX1", 0, scale, width, height) + rgba)\n'
)


def controlled_export(root, mock, descriptor_title):
    bundle = root / "bundle"
    bundle.mkdir()
    (bundle / "page.loomb").write_bytes(b"controlled page")
    (root / "descriptor.json").write_text(
        json.dumps({"title": descriptor_title, "scripts": [{"name": "old"}]}, ensure_ascii=False),
        encoding="utf-8",
    )
    shutil.copyfile(mock, root / "expected.mock.json")
    scripts = {
        "prepare": (
            'import shutil, sys\nfrom pathlib import Path\n'
            'page, opening = map(Path, sys.argv[1:])\n'
            'assert page.read_bytes() == b"controlled page"\n'
            'assert page.with_suffix(".mock.json").read_bytes() == Path("expected.mock.json").read_bytes()\n'
            'opening.mkdir()\n'
            'shutil.copyfile("descriptor.json", opening / "script.json")\n'
            'shutil.copyfile("right.py", opening / "__main__.py")\n'
        ),
        "project": (
            'import json, sys\nfrom pathlib import Path\n'
            'opening, hosts = map(Path, sys.argv[1:])\n'
            'model = json.loads((opening / "script.json").read_bytes())\n'
            'assert model["title"] == json.loads(Path("descriptor.json").read_bytes())["title"]\n'
            'assert model["scripts"] == [{"name":"default","scenario":"default","steps":[]}]\n'
            'assert (opening / "steps").read_bytes().strip() == b"1"\n'
            'hosts.write_bytes(b"hosts")\n'
            'sys.stdout.buffer.write(b"projection")\n'
        ),
        "pixels": PICTURE,
        "right.py": (
            'import sys\nfrom pathlib import Path\n'
            'assert Path(sys.argv[1]).read_bytes() == b"hosts"\n'
            'assert sys.stdin.buffer.read() == b"projection"\n'
        ) + PICTURE,
    }
    for name, source in scripts.items():
        (root / name).write_text(source, encoding="utf-8")
    env = dict(os.environ, LC_ALL="C", PYTHONUTF8="0", PYTHONCOERCECLOCALE="0",
               PYTHONDONTWRITEBYTECODE="1")
    env.pop("LOOM_PROOF_PICTURE_CATALOG", None)
    output = root / "output"
    result = subprocess.run(
        [sys.executable, "-X", "utf8=0", "-B", HOSTED, bundle, mock, sys.executable,
         sys.executable, output, "--name", "child.story"],
        cwd=root, env=env, capture_output=True, timeout=30,
    )
    return result, output


class HostedChildEncoding(unittest.TestCase):
    def assert_export(self, mock_title, descriptor_title):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            mock = root / "mock.json"
            mock.write_text(json.dumps({"theme": "dark", "title": mock_title}, ensure_ascii=False),
                            encoding="utf-8")
            result, output = controlled_export(root, mock, descriptor_title)
            self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
            entries = json.loads((output / "images.json").read_bytes())
            self.assertEqual(entries, [
                {"name": "child.story", "mode": "night", "width": 2, "height": 1,
                 "scale": scale, "file": f"{scale}.lpib"}
                for scale in (1, 2)
            ])
            for scale in (1, 2):
                self.assertEqual((output / f"{scale}.lpib").read_bytes(),
                                 struct.pack("<4sIId", b"LPIB", 2 * scale, scale, scale)
                                 + bytes([64, 6, 128, 128, 3, 1, 255, 255]) * (scale * scale))

    def test_ascii_control(self):
        self.assert_export("story", "opening")

    def test_unicode_mock_uses_utf8(self):
        self.assert_export("story \U0001f600", "opening")

    def test_unicode_descriptor_uses_utf8(self):
        self.assert_export("story", "opening \U0001f600")


if __name__ == "__main__":
    unittest.main()
