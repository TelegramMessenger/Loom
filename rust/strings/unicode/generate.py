import struct
import unicodedata as unicode
from pathlib import Path

if unicode.unidata_version != "17.0.0":
    raise SystemExit("This table requires the Unicode 17.0.0 database.")
out = Path(__file__).resolve().parent
classes = bytearray()
indexes = bytearray()
values = bytearray()
for code in range(0x110000):
    scalar = chr(code)
    combining = unicode.combining(scalar)
    if combining:
        classes.extend(struct.pack("<IB", code, combining))
    if 0xac00 <= code < 0xd7a4:
        continue
    nfd = unicode.normalize("NFD", scalar)
    if nfd != scalar:
        indexes.extend(struct.pack("<IHB", code, len(values) // 4, len(nfd)))
        for element in nfd:
            values.extend(struct.pack("<I", ord(element)))
for name, data in [("classes", classes), ("indexes", indexes), ("values", values)]:
    (out / (name + ".bin")).write_bytes(data)
