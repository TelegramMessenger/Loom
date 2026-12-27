import os
import gzip
import io
import struct
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

from pixels import save_frames
from swift_frames import cache_path, populate


class SwiftFrames(unittest.TestCase):
    def test_partial_or_failed_capture_is_never_published(self):
        stream = struct.pack("<4sIIII", b"LPX1", 0, 1, 1, 1) + b"rgba"
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "record.gz"
            for data in (stream[:-1], stream + b"x", stream.replace(b"LPX1", b"LPXW")):
                with self.assertRaises(ValueError):
                    populate(target, lambda out: save_frames(io.BytesIO(data), out, 1, 1, b"LPX1"))
                self.assertFalse(target.exists())

            def failed(output):
                save_frames(io.BytesIO(stream), output, 1, 1, b"LPX1")
                raise ValueError("recorder exited with error")

            with self.assertRaisesRegex(ValueError, "recorder exited"):
                populate(target, failed)
            self.assertFalse(target.exists())

    def test_concurrent_readers_reuse_exact_bytes_including_slot_manifests(self):
        raw = struct.pack("<4sI", b"SLT1", 4) + b"rows" + struct.pack("<4sIIII", b"LPXW", 0, 2, 1, 1) + b"rgba"
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "record.gz"
            calls = []

            def record(out):
                calls.append(1)
                save_frames(io.BytesIO(raw), out, 1, 2, b"LPXW")

            def read(_):
                populate(target, record)
                return gzip.decompress(target.read_bytes())

            with ThreadPoolExecutor(4) as workers:
                self.assertEqual(list(workers.map(read, range(8))), [raw] * 8)
            self.assertEqual(read(0), raw)
            if os.name == "posix":
                self.assertEqual(len(calls), 1)

    @patch("swift_frames.linked_libraries", return_value=())
    def test_key_tracks_recording_inputs_and_ignores_other_bundles(self, _):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            swift = root / "swift"
            swift.write_bytes(b"recorder")
            bundle = root / "12"
            bundle.mkdir()
            catalog = root / "art"
            for mode in ("day", "night"):
                (catalog / mode).mkdir(parents=True)
            env = {"LOOM_PROOF_PICTURE_CATALOG": str(catalog)}

            def key(scale="1", **extra):
                return cache_path(root, [swift, "pixels", bundle, scale], dict(env, **extra))

            initial = key()
            (catalog / "bundles").mkdir()
            self.assertEqual(initial, key())
            values = [initial, key("2"), key(LOOM_PROOF_WHITE_HOST="1")]
            (catalog / "night/a").write_bytes(b"art")
            values.append(key())
            (bundle / "script.json").write_text("{}")
            values.append(key())
            swift.write_bytes(b"other recorder")
            values.append(key())
            self.assertEqual(len(set(values)), len(values))
