import base64
import gzip
from pathlib import Path
import struct
import tempfile
import unittest

from picture_requests import frame_requests, inline_names, requests


class PictureRequestsTests(unittest.TestCase):
    def image(self, path, name, width, height):
        rect = b",".join(b"d" + struct.pack(">d", n).hex().encode() for n in (0, 0, width, height))
        return (b"0\t" + path + b"\tdisplay.2\t[saW1hZ2U=,[" + rect + b"],n]\n" +
                b"0\t" + path + b"\tpaint.image\ts" + base64.b64encode(name.encode()) + b"\n")

    def test_inline_pictures_come_from_drawn_text_and_keep_their_host_prefix(self):
        span = b"r[[sZW1vamk=,s" + base64.b64encode(b"image:star_small") + b"]]"
        plain = b"r[[sZW1vamk=,s" + base64.b64encode(b"emoji:12") + b"]]"
        frame = (b"0\tstate\tkey\t[" + span + b"]\n" +
                 b"0\t@1\tdisplay.0\t[group,[[text,[" + span + b"," + plain + b"]]]]\n")
        self.assertEqual(list(inline_names(frame)), ["image:star_small"])

    def test_inline_images_and_timed_media_are_distinct_host_keys(self):
        def field(key, value):
            return b"[s" + base64.b64encode(key) + b",s" + base64.b64encode(value) + b"]"
        fields = [field(b"image", b"Icon_Quote"), field(b"emoji", b"lottie:ton_logo:once"),
                  field(b"text", b"image:literal"), field(b"emoji", b"image:")]
        frame = b"0\t@0\tdisplay.1\t[text,[" + b",".join(fields) + b"]]\n"
        self.assertEqual(list(inline_names(frame)), ["Icon_Quote", "lottie:ton_logo:once"])

    def test_text_supplies_the_picture_only_when_image_is_empty(self):
        text = b"0\t@1\tpaint.text\ts" + base64.b64encode(b"fallback") + b"\n"
        for name in ("", "explicit"):
            image = self.image(b"@1", name, 12, 14)
            for frame in (text + image, image + text):
                self.assertEqual(list(frame_requests(frame)), [(name or "fallback", 12, 14)])

    def test_preserves_sizes_and_scales_by_instance_across_steps(self):
        with tempfile.TemporaryDirectory() as temp:
            file = Path(temp) / "steps.gz"
            frame = self.image(b"@1", "agentAvatar:🧪", 20, 18.5) + self.image(b"@2", "hidden", 0, 1)
            with gzip.open(file, "wb") as stream:
                for data in (frame, frame + self.image(b"@3", "agentAvatar:🧪", 40, 40)):
                    stream.write(struct.pack("<II", 0, len(data)) + data)
            self.assertEqual(list(requests(file, 2)), [
                dict(name="agentAvatar:🧪", width=w, height=h, scale=s)
                for w, h in ((20, 18.5), (40, 40)) for s in (1, 2)
            ])
            with self.assertRaises(ValueError):
                list(requests(file, 1))
            with self.assertRaises(ValueError):
                list(requests(file, 3))


if __name__ == "__main__":
    unittest.main()
