import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from unittest.mock import patch

from picture_catalog import picture_key
from pixels import page
from replay import prepare


def check(swift, native):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "resize.loom"
        source.write_text('''state height = 660
on resize() { height = 510 }

ZStack(alignment: .topLeading) {
    Media("stripes").frame(width: 350, height: height).padding(10).animation(duration: 0.4, curve: "linear")
}.frame(width: 370, height: 680)
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=370, height=680,
            actions=[{"advance": 200}, {"handle": {"name": "resize", "args": []}},
                     {"advance": 50}, {"advance": 100}, {"advance": 150}, {"advance": 200}])))
        bundle = root / "0"
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(bundle=str(bundle), page=str(source), recorded=True)
        folder = root / "projection/0"
        folder.mkdir(parents=True)
        prepare(swift, row, folder, root / "telegram/profile")
        for scale in (1, 2):
            target = root / "bundles/0" / str(scale) / "day"
            target.mkdir(parents=True)
            width = 330 * scale
            stripe = bytes([0, 0, 0, 255, 255, 255, 255, 255]) * (width // 2)
            for height in (640, 490):
                key = picture_key(dict(name="stripes", width=330, height=height))
                header = struct.pack("<4sIId", b"LPIB", width, height * scale, scale)
                (target / key).write_bytes(header + stripe * (height * scale))
        with patch.dict("os.environ", LOOM_PROOF_PICTURE_CATALOG=str(root)):
            result = page(row, swift, native, 120, root)
        for scale in ("1", "2"):
            frame = result[scale]
            if (frame["status"] != "equal" or frame.get("unboundMedia")
                    or frame["nonuniformFrames"] != frame["steps"] or frame["steps"] < 7):
                raise ValueError(f"resized host at {scale}x: {frame}")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
