import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def check(recorder):
    with tempfile.TemporaryDirectory() as temp:
        page = Path(temp) / "ink.loom"
        bundle = Path(temp) / "bundle"
        page.write_text('''import text

ZStack(alignment: .topLeading) {
    let font = ["size": 15, "weight": "bold", "design": "rounded"]
    Rect().fill(text.ink("A", font) == nil ? "#ff0000" : "#00ff00").frame(width: 16, height: 16)
    Text("A").font(size: font.size, weight: font.weight, design: font.design).color("#ffffff").offset(x: 24)
}.fillWidth().fillHeight().background("#000000")
''')
        subprocess.run([recorder, "prepare", page, bundle], check=True)
        for scale in (1, 2):
            data = subprocess.check_output([recorder, "pixels", bundle, str(scale)],
                                           env=dict(os.environ, LOOM_CAPTURE_RETAIN_RESOURCES="1"))
            magic, step, factor, width, height = struct.unpack_from("<4sIIII", data)
            if (magic, step, factor) != (b"LPX1", 0, scale):
                raise ValueError("missing first pixel checkpoint")
            frame = data[20:20 + 4 * width * height]
            if len(frame) != 4 * width * height or frame.count(bytes((0, 255, 0, 255))) != (16 * scale) ** 2:
                raise ValueError(f"text.ink failed before the first {scale}x frame")
            if not any(frame[0::4]):
                raise ValueError(f"measured glyph missing from the first {scale}x frame")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
