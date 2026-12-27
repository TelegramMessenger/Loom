from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest

from picture_catalog import catalog_for, prepare


class PictureCatalogTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.output = self.folder / "catalog"
        self.shared = self.folder / "shared"
        self.key = "peer:1".encode().hex()
        self.packet = struct.pack("<4sIId4B", b"LPIB", 1, 1, 2, 0, 0, 1, 255)
        for mode in ("day", "night"):
            directory = self.shared / mode
            directory.mkdir(parents=True)
            (directory / self.key).write_bytes(self.packet)
        (self.folder / "host").write_bytes(self.packet[:-2] + bytes([2, 255]))
        self.entry = dict(mode="day", scale=1, name="peer:1", file="host")

    def test_overrides_are_local_to_one_bundle_appearance_and_scale(self):
        prepare(self.output, [self.shared], self.folder, {"12": [self.entry]})
        for bundle in ("12", "13"):
            for scale in (1, 2):
                catalog = catalog_for(self.output, Path(bundle), scale)
                for mode in ("day", "night"):
                    image = catalog / mode / self.key
                    expected = 2 if (bundle, scale, mode) == ("12", 1, "day") else 1
                    self.assertEqual(image.read_bytes()[-2], expected)
        self.assertEqual((self.shared / "day" / self.key).read_bytes(), self.packet)

    def test_same_bitmap_requested_at_two_layout_sizes_has_one_binding(self):
        data = (self.folder / "host").read_bytes()
        (self.folder / "second").write_bytes(data)
        rows = [self.entry, dict(self.entry, file="second")]
        prepare(self.output, [], self.folder, {"12": rows})
        catalog = catalog_for(self.output, Path("12"), 1)
        self.assertEqual((catalog / "day" / self.key).read_bytes(), data)

    def test_rejects_conflicting_images_and_truncated_rows_atomically(self):
        (self.folder / "another").write_bytes(self.packet)
        (self.folder / "broken").write_bytes(self.packet[:-1])
        for rows in ([self.entry, dict(self.entry, file="another")], [dict(self.entry, file="broken")]):
            with self.assertRaises(ValueError):
                prepare(self.output, [], self.folder, {"12": rows})
            self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
