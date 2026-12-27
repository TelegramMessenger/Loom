import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def check(recorder):
    with tempfile.TemporaryDirectory() as temp:
        page = Path(temp) / "clock.loom"
        bundle = Path(temp) / "bundle"
        page.write_text('''import time

state value = -1
on sample() { value = time.media() }
ZStack(alignment: .topLeading) {
    Rect().fill(value == 0 ? "#00ff00" : value == 0.25 ? "#0000ff" : "#ff0000").frame(width: 8, height: 8)
}.fillWidth().fillHeight().background("#000000")
''')
        page.with_suffix(".test.loom").write_text('''test "sample the fixture clock" {
    handle("sample")
    advance(250)
    handle("sample")
}
''')
        subprocess.run([recorder, "prepare", page, bundle], check=True)
        steps = int((bundle / "steps").read_text())
        for scale in (1, 2):
            data = subprocess.check_output([recorder, "pixels", bundle, str(scale)],
                                           env=dict(os.environ, LOOM_CAPTURE_RETAIN_RESOURCES="1"))
            offset = 0
            for index in range(steps):
                magic, step, factor, width, height = struct.unpack_from("<4sIIII", data, offset)
                if (magic, step, factor) != (b"LPX1", index, scale):
                    raise ValueError("missing pixel checkpoint")
                offset += 20
                end = offset + 4 * width * height
                if index in (steps - 3, steps - 1):
                    ink = bytes((0, 255, 0, 255)) if index == steps - 3 else bytes((0, 0, 255, 255))
                    if data.count(ink, offset, end) != (8 * scale) ** 2:
                        raise ValueError(f"wrong media time at {scale}x checkpoint {step}")
                offset = end
            if offset != len(data):
                raise ValueError("wrong pixel stream length")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
