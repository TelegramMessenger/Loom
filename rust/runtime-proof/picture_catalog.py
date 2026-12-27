"""Freeze shared and page-specific host images for the two pixel recorders."""

import argparse
import filecmp
from collections import defaultdict
import json
import os
from pathlib import Path
import shutil
import struct
import tempfile


def validate(path):
    with path.open("rb") as stream:
        header = stream.read(20)
        if len(header) != 20:
            raise ValueError(f"incomplete picture header in {path}")
        magic, width, height, scale = struct.unpack("<4sIId", header)
        if (magic != b"LPIB" or not (1 <= width <= 4096 and 1 <= height <= 4096)
                or not 0.125 <= scale <= 16 or path.stat().st_size != 20 + width * height * 4):
            raise ValueError(f"invalid picture {path}")


def catalog_for(root, bundle, scale):
    local = root / "bundles" / bundle.name / str(scale)
    return local if local.is_dir() else root


def prepare(root, shared, packets, rows):
    if root.exists():
        raise ValueError("output already exists")
    root.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root.parent) as temp:
        staged = Path(temp) / "catalog"
        sources = {}
        for mode in ("day", "night"):
            folder = staged / mode
            folder.mkdir(parents=True)
            for catalog in shared:
                for source in (catalog / mode).iterdir():
                    name = bytes.fromhex(source.name)
                    if not 0 < len(name) <= 120 or name.hex() != source.name:
                        raise ValueError("invalid shared image name")
                    validate(source)
                    shutil.copyfile(source, folder / source.name)

        for bundle, entries in rows.items():
            if not bundle.isascii() or not bundle.isdecimal():
                raise ValueError("invalid bundle identifier")
            pictures = defaultdict(set)
            for entry in entries:
                mode, scale = entry["mode"], entry["scale"]
                key = entry["name"].encode()
                if mode not in ("day", "night") or type(scale) is not int or scale not in (1, 2):
                    raise ValueError("invalid picture variant")
                if not 0 < len(key) <= 120 or b"\0" in key:
                    raise ValueError("invalid picture name")
                path = (packets / entry["file"]).resolve(strict=True)
                if not path.is_relative_to(packets.resolve()):
                    raise ValueError("picture outside the packet directory")
                pictures[scale, mode, key.hex()].add(path)
            for (scale, mode, key), paths in pictures.items():
                source, *alternatives = sorted(paths)
                if source not in sources:
                    validate(source)
                for other in alternatives:
                    validate(other)
                    if not filecmp.cmp(source, other, shallow=False):
                        raise ValueError(f"conflicting host images for bundle {bundle} at {scale}x, {mode}, {key}")
                dest = staged / "bundles" / bundle / str(scale)
                if not dest.exists():
                    for variant in ("day", "night"):
                        shutil.copytree(staged / variant, dest / variant, copy_function=os.link)
                image = dest / mode / key
                image.unlink(missing_ok=True)
                if source in sources:
                    os.link(sources[source], image)
                else:
                    shutil.copyfile(source, image)
                    sources[source] = image
        staged.rename(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("packets", type=Path)
    parser.add_argument("index", type=Path)
    parser.add_argument("--shared", action="append", type=Path, default=[])
    args = parser.parse_args()
    prepare(args.output, args.shared, args.packets, json.loads(args.index.read_text()))


if __name__ == "__main__":
    main()
