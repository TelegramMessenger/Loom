import base64
import gzip
import io
import json
from pathlib import Path
import struct
import tempfile
import unittest

from theme_names import names, requested


def packet(data):
    return struct.pack("<I", len(data)) + data


def row(name, prop=b"image"):
    return b"0\t@0\tpaint." + prop + b"\ts" + base64.b64encode(name) + b"\n"


class ThemeNames(unittest.TestCase):
    def test_all_steps_only_image_properties(self):
        data = packet(row(b"icon.command")) + packet(row(b"icon.star") + row(b"peer:2"))
        data += packet(b"") + packet(row(b"icon.star") + row(b"theme:Menu:white:0.8")
                                      + row(b"icon.label", b"text"))
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            bundle = base / "bundles/1"
            bundle.mkdir(parents=True)
            (bundle / "steps").write_text("2")
            target = base / "projection/1"
            target.mkdir(parents=True)
            (target / "steps.gz").write_bytes(gzip.compress(data))
            manifest = base / "results.jsonl"
            manifest.write_text(json.dumps(dict(bundle=str(bundle), recorded=True)))
            self.assertEqual(requested(manifest), {"icon.star", "theme:Menu:white:0.8"})

    def test_inventory_uses_each_recorded_projection(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp)
            bundle = base / "bundles/1"
            bundle.mkdir(parents=True)
            (bundle / "steps").write_text("1")
            corpus = base / "original"
            explicit = base / "updated"
            for path, name in ((base / "projection/1", b"icon.local"),
                               (corpus / "projection/1", b"icon.original"),
                               (explicit, b"icon.updated")):
                path.mkdir(parents=True)
                (path / "steps.gz").write_bytes(gzip.compress(packet(b"") + packet(row(name))))
            manifest = base / "drawing.jsonl"
            for options, name in (({"corpus": str(corpus)}, "icon.original"),
                                  ({"corpus": str(corpus), "projection": str(explicit)}, "icon.updated")):
                with self.subTest(name=name):
                    manifest.write_text(json.dumps(dict(bundle=str(bundle), recorded=True, **options)))
                    self.assertEqual(requested(manifest), {name})

    def test_rejects_incomplete_and_extra_checkpoints(self):
        step = packet(b"") + packet(row(b"icon.image"))
        for data in (step[:2], step[:-1], step + step, struct.pack("<I", (256 << 20) + 1)):
            with self.assertRaises(ValueError):
                list(names(io.BytesIO(data), 1))

    def test_invalid_catalog_keys_are_not_truncated(self):
        for name in (b"icon.a\nb", b"theme:\0", b"icon." + b"a" * 116):
            with self.assertRaises(ValueError):
                list(names(io.BytesIO(packet(b"") + packet(row(name))), 1))
