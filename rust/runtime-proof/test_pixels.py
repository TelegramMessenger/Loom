import gzip
import io
import json
import os
import struct
import sys
import tempfile
import unittest
from pathlib import Path

from first_causes import cause, write_causes
from pixels import capture, compare, select_pages


def frame(step, scale, width, height, pixels):
    return struct.pack("<4sIIII", b"LPX1", step, scale, width, height) + pixels


class PixelComparison(unittest.TestCase):
    def test_every_pixel_at_both_scales(self):
        sizes = []
        for scale in (1, 2):
            width, height = 3 * scale, 37 * scale
            pixels = bytes(range(4)) * (width * height)
            stream = b"".join(frame(i, scale, width, height, pixels) for i in range(2))
            self.assertEqual(compare(io.BytesIO(stream), io.BytesIO(stream), 2, scale, sizes),
                             {"status": "equal", "steps": 2, "nonuniformFrames": 0})
            changed = stream[:-1] + b"\x04"
            diff = compare(io.BytesIO(stream), io.BytesIO(changed), 2, scale, [])
            self.assertEqual((diff["step"], diff["x"], diff["y"]), (1, width - 1, height - 1))
            self.assertEqual((diff["swiftRGBA"], diff["rustRGBA"]), ([0, 1, 2, 3], [0, 1, 2, 4]))

    def test_compressed_replay_and_exit_status(self):
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder) / "steps.gz"
            source.write_bytes(gzip.compress(b"abc" * 100000))
            command = [Path(sys.executable), "-c", "import sys; print(len(sys.stdin.buffer.read()))"]
            with capture(command, 5, os.environ, source) as output:
                self.assertEqual(output.read(), b"300000\n")
            command[-1] = "import sys; print('renderer failed', file=sys.stderr); sys.exit(1)"
            with self.assertRaisesRegex(ValueError, "renderer failed"):
                with capture(command, 5, os.environ, source) as output:
                    self.assertEqual(output.read(), b"")

    def test_first_cause_counts_a_recorded_page_once(self):
        missing = dict(status="unavailable", error='Error: "frame 2: picture peer:1: Resource"')
        difference = dict(status="different", step=4, x=1, y=0)
        rows = [
            {"page": "pane", "bundle": "0", "status": "different", "1": difference, "2": missing},
            {"page": "list", "bundle": "1", "status": "unavailable", "1": missing, "2": missing},
            {"page": "record failure", "recorded": False, "status": "unavailable"},
            {"page": "same", "status": "equal"},
        ]
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "causes.tsv"
            write_causes(rows, output)
            self.assertEqual(output.read_text().splitlines(), [
                "cause\tpages\texamples", "named picture (peer:)\t2\tlist | pane",
            ])

    def test_cause_replay_uses_current_bundles_and_requires_both_scales(self):
        rows = [dict(page=f"/new/generated/{name}.loom", bundle=f"/new/bundles/{i}", recorded=True)
                for i, name in enumerate(["visible", "uniform", "hosted"])]
        visible = dict(status="equal", nonuniformFrames=1)
        prior = [dict(row, page=row["page"].replace("/new/", "/old/"), status="equal",
                      **{"1": visible, "2": visible}) for row in rows]
        prior[1]["2"] = dict(status="equal", nonuniformFrames=0)
        prior[2]["status"] = "unavailable"
        prior[2]["1"] = dict(status="unavailable", error="frame 1: hosted slot rows")
        with tempfile.TemporaryDirectory() as folder:
            previous = Path(folder) / "results.jsonl"
            previous.write_text("".join(json.dumps(row) + "\n" for row in prior))
            self.assertEqual(select_pages(rows, previous, ["uniform frames", "hosted slot"]), rows[1:])
            with self.assertRaisesRegex(ValueError, "no pages"):
                select_pages(rows, previous, ["unknown"])

    def test_missing_property_uses_its_resource_name(self):
        outcome = dict(status="unavailable", error='Error: "frame 3: missing display property 164 on element 8"')
        self.assertEqual(cause(outcome, Path("."), 2), (3, "missing display property preventsCapture"))

    def test_incomplete_and_mislabeled_captures(self):
        shot = frame(0, 1, 2, 1, bytes(8))
        for bad in (b"", shot[:-1], shot + b"x", frame(1, 1, 2, 1, bytes(8)),
                    frame(0, 2, 2, 1, bytes(8)), frame(0, 1, 0, 1, b"")):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                compare(io.BytesIO(shot), io.BytesIO(bad), 1, 1, [])
        wrong_size = frame(0, 2, 2, 1, bytes(8))
        with self.assertRaises(ValueError):
            compare(io.BytesIO(wrong_size), io.BytesIO(wrong_size), 1, 2, [(2, 1)])
