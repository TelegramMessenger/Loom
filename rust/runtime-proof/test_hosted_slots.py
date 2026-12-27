import io
import struct
import unittest

from pixels import compare


def packet(step, *names, color=12):
    entries = b"".join(struct.pack("<4sI", b"SLT1", len(name)) + name for name in names)
    return entries + struct.pack("<4sIIII", b"LPX1", step, 1, 2, 1) + bytes([0, 0, 0, 255, color, 0, 0, 255])


class HostedSlots(unittest.TestCase):
    def test_matching_unbound_hosts_still_compare_every_pixel(self):
        left = packet(0, b"one", b"two")
        right = packet(0, b"two", b"one")
        result = compare(io.BytesIO(left), io.BytesIO(right), 1, 1, [])
        self.assertEqual(result, dict(status="equal", steps=1, nonuniformFrames=1, unboundMedia=["one", "two"]))
        changed = packet(0, b"one", b"two", color=13)
        diff = compare(io.BytesIO(left), io.BytesIO(changed), 1, 1, [])
        self.assertEqual((diff["status"], diff["x"]), ("different", 1))

    def test_identical_pixels_cannot_hide_missing_host_content(self):
        for other in [(), (b"other",), (b"one", b"one")]:
            with self.assertRaisesRegex(ValueError, "hosted slot"):
                compare(io.BytesIO(packet(0, b"one")), io.BytesIO(packet(0, *other)), 1, 1, [])
        with self.assertRaisesRegex(ValueError, "hosted slot"):
            compare(io.BytesIO(packet(0) + packet(1, b"two")), io.BytesIO(packet(0, b"two") + packet(1)), 2, 1, [])

    def test_invalid_slot_manifests(self):
        for length in [0, 4097, 0xffffffff]:
            stream = struct.pack("<4sI", b"SLT1", length)
            with self.assertRaisesRegex(ValueError, "manifest"):
                compare(io.BytesIO(stream), io.BytesIO(stream), 1, 1, [])
