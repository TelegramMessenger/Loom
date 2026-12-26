import struct
import unicodedata as unicode
from pathlib import Path

if unicode.unidata_version != "17.0.0":
    raise SystemExit("This table requires the Unicode 17.0.0 database.")
out = Path(__file__).resolve().parent
classes = bytearray()
indexes = bytearray()
values = bytearray()
pairs = []
changing = set()
starts = {}
for code in range(0x110000):
    scalar = chr(code)
    combining = unicode.combining(scalar)
    if combining:
        classes.extend(struct.pack("<IB", code, combining))
        changing.add(code)
    if 0xac00 <= code < 0xd7a4:
        continue
    nfd = unicode.normalize("NFD", scalar)
    if nfd != scalar:
        indexes.extend(struct.pack("<IHB", code, len(values) // 4, len(nfd)))
        for element in nfd:
            values.extend(struct.pack("<I", ord(element)))
        if unicode.normalize("NFC", scalar) != scalar:
            changing.add(code)
        elif len(nfd) > 1:
            first, second = [int(part, 16) for part in unicode.decomposition(scalar).split()]
            pairs.append((first, second, code))
            starts[code] = ord(nfd[0])
seconds = {second for _, second, _ in pairs}
changing.update(seconds, (code for code, start in starts.items() if start in seconds))
changing.update(range(0x1161, 0x1176), range(0x11a8, 0x11c3))
edges = [code for code in range(0x110001) if (code in changing) != (code - 1 in changing)]
tables = {
    "classes": classes,
    "indexes": indexes,
    "values": values,
    "pairs": b"".join(struct.pack("<3I", *pair) for pair in sorted(pairs)),
    "changing": struct.pack(f"<{len(edges)}I", *edges),
}
for name, data in tables.items():
    (out / (name + ".bin")).write_bytes(data)
