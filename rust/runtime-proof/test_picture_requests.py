import base64
import gzip
from pathlib import Path
import struct
import tempfile
import unittest

from picture_requests import frame_requests, inline_names, page_requests, requests


class PictureRequestsTests(unittest.TestCase):
    def image(self, path, name, width, height):
        rect = b",".join(b"d" + struct.pack(">d", n).hex().encode() for n in (0, 0, width, height))
        return (b"0\t" + path + b"\tdisplay.2\t[saW1hZ2U=,[" + rect + b"],n]\n" +
                b"0\t" + path + b"\tpaint.image\ts" + base64.b64encode(name.encode()) + b"\n")

    def test_checkmark_uses_the_same_frame_as_its_image(self):
        frame = self.image(b"@0", "icon.empty", 22, 22)
        frame += b"0\t@0\tpaint.checkmark\ts" + base64.b64encode(b"icon.checked") + b"\n"
        self.assertEqual(list(frame_requests(frame)), [("icon.empty", 22, 22), ("icon.checked", 22, 22)])
        self.assertEqual(list(frame_requests(frame.replace(base64.b64encode(b"icon.empty"), b""))), [("icon.checked", 22, 22)])

    def test_inline_pictures_come_from_drawn_text_and_keep_their_host_prefix(self):
        span = b"r[[sZW1vamk=,s" + base64.b64encode(b"image:star_small") + b"]]"
        plain = b"r[[sZW1vamk=,s" + base64.b64encode(b"emoji:12") + b"]]"
        frame = (b"0\tstate\tkey\t[" + span + b"]\n" +
                 b"0\t@1\tdisplay.0\t[group,[[text,[" + span + b"," + plain + b"]]]]\n")
        self.assertEqual(list(inline_names(frame)), ["image:star_small"])

    def test_custom_emoji_file_ids_are_collected_from_visible_spans(self):
        def span(name):
            return b"r[[sZW1vamk=,s" + base64.b64encode(name) + b"]]"
        names = [b"11", b"22", b"9223372036854775807", b"-19", b"emoji:12", b"image:"]
        frame = (b"0\tstate\tname\t" + span(b"42") + b"\n" +
                 b"0\t@1\tdisplay.14\t[text,[" + b",".join(map(span, names)) + b"]]\n")
        self.assertEqual(list(inline_names(frame)), ["11", "22", "9223372036854775807", "-19"])

    def test_host_named_emoji_include_opaque_keys_but_skip_benchmark_frames(self):
        names = [b"monoforum.avatar.9", b"auctionBidGift", b"story-strip-avatar:24:2",
                 b"selectColorCollectionIcon:", b"emoji:12", b"sticker:3", b"lottie:"]
        spans = [b"r[[sZW1vamk=,s" + base64.b64encode(name) + b"]]" for name in names]
        frame = b"0\t@1\tdisplay.0\t[text,[" + b",".join(spans) + b"]]\n"
        self.assertEqual(list(inline_names(frame)), [name.decode() for name in names[:4]])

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

    def test_expanded_manifest_follows_the_projection_used_by_the_pixel_recorder(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "bundles" / "7"
            bundle.mkdir(parents=True)
            (bundle / "steps").write_text("1")
            row = dict(page="example.loom", bundle=str(bundle))
            for key, directory in (("default", root / "projection" / "7"),
                                   ("corpus", root / "other" / "projection" / "7"),
                                   ("projection", root / "expanded")):
                directory.mkdir(parents=True)
                frame = self.image(b"@1", key, 12, 14)
                with gzip.open(directory / "steps.gz", "wb") as stream:
                    stream.write(struct.pack("<II", 0, len(frame)) + frame)
                if key == "corpus":
                    row[key] = str(root / "other")
                elif key == "projection":
                    row[key] = str(directory)
                self.assertEqual(page_requests(row, root)["requests"], [
                    dict(name=key, width=12, height=14, scale=scale) for scale in (1, 2)
                ])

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
