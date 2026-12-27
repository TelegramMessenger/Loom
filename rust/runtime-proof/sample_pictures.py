"""Make named picture samples from a selected picture_requests.py inventory."""

import argparse
import json
from pathlib import Path
import struct
import zlib


def landscape(name, mode, scale):
    seed = zlib.crc32(name.encode())
    sky = 192 if mode == "day" else 90
    ridge = (64, 96 + (seed & 95), 16 + (seed >> 8 & 95), 255)
    side = 16 * scale
    data = bytearray(struct.pack("<4sIId", b"LPIB", side, side, scale))
    for row in range(side):
        y = row // scale
        for column in range(side):
            x = column // scale
            if (x - 11) ** 2 + (y - 4) ** 2 < 6:
                data.extend((35, 201, 255, 255))
            elif y >= min(12 - abs(7 - x) // 2, 5 + abs(4 - x)):
                data.extend(ridge)
            else:
                data.extend((sky, 75 + y * 8, 40 + (seed >> 16 & 95), 255))
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inventory", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    names = set()
    with args.inventory.open() as rows:
        for row in map(json.loads, rows):
            names.update(item["name"] for item in row["requests"])
            names.update(row["inline"])
    args.output.mkdir()
    images = []
    for index, name in enumerate(sorted(names)):
        for mode in ("day", "night"):
            for scale in (1, 2):
                file = f"{index}-{mode}-{scale}.lpib"
                (args.output / file).write_bytes(landscape(name, mode, scale))
                images.append(dict(mode=mode, scale=scale, file=file, name=name))
    (args.output / "images.json").write_text(json.dumps(images))


if __name__ == "__main__":
    main()
