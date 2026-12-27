"""Collect icon and theme requests after the page has evaluated its image expressions."""

import argparse
import base64
import gzip
import json
from pathlib import Path
import re
import struct

from first_causes import projection_directory


def packet(stream):
    header = stream.read(4)
    if len(header) != 4:
        raise ValueError("incomplete projection header")
    size, = struct.unpack("<I", header)
    if size > 256 << 20:
        raise ValueError("oversized projection packet")
    payload = stream.read(size)
    if len(payload) != size:
        raise ValueError("incomplete projection packet")
    return payload


def names(stream, steps):
    encoded = set()
    for _ in range(steps):
        packet(stream)
        projection = packet(stream)
        encoded.update(re.findall(rb"\tpaint\.(?:image|checkmark)\ts([^\n]*)", projection))
    if stream.read(1):
        raise ValueError("unexpected projection after last step")
    for token in encoded:
        raw = base64.b64decode(token, validate=True)
        if raw.startswith((b"icon.", b"theme:")):
            if len(raw) > 120 or any(c in raw for c in (b"\n", b"\r", b"\0")):
                raise ValueError(f"unrepresentable catalog key {raw!r}")
            yield raw.decode("utf-8")


def requested(manifest):
    result = set()
    with manifest.open() as rows:
        for row in map(json.loads, rows):
            if not row["recorded"]:
                continue
            bundle = Path(row["bundle"])
            steps = int((bundle / "steps").read_text())
            source = projection_directory(row, manifest.parent) / "steps.gz"
            with gzip.open(source, "rb") as stream:
                result.update(names(stream, steps))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--missing-from", type=Path)
    args = parser.parse_args()
    for name in sorted(requested(args.manifest)):
        if args.missing_from and all((args.missing_from / variant / name.encode().hex()).is_file()
                                     for variant in ("day", "night")):
            continue
        print(name)


if __name__ == "__main__":
    main()
