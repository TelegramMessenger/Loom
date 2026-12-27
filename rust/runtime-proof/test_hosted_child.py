import io
import struct
import unittest

from hosted_child import picture


def child(rgba, scale=1, magic=b"LPX1"):
    return struct.pack("<4sIIII", magic, 0, scale, 2, 1) + bytes(rgba)


class HostedChild(unittest.TestCase):
    def test_equal_nonuniform_rgba_becomes_premultiplied_bgra(self):
        data = child([255, 12, 128, 128, 255, 1, 3, 255])
        w, h, result = picture(io.BytesIO(data), io.BytesIO(data), 1)
        self.assertEqual((w, h), (2, 1))
        self.assertEqual(result, struct.pack("<4sIId", b"LPIB", 2, 1, 1) + bytes([64, 6, 128, 128, 3, 1, 255, 255]))

    def test_no_missing_content_or_lossy_match_can_enter_the_parent(self):
        rgba = [100, 2, 3, 1, 6, 7, 8, 255]
        frame = child(rgba)
        unbound = struct.pack("<4sI", b"SLT1", 1) + b"x" + frame
        empty = child([255] * 8)
        for left, right in ((unbound, unbound), (empty, empty), (frame, child([101] + rgba[1:])),
                            (frame, frame[:-1]), (frame, child(rgba, 2)), (frame, frame + frame)):
            with self.subTest(length=len(right)), self.assertRaises(ValueError):
                picture(io.BytesIO(left), io.BytesIO(right), 1)
