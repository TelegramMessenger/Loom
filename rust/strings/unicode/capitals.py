import struct
import sys
from pathlib import Path

LETTER, INSIDE, FIXED = 1, 2, 3
BREAKING = "\u00aa\u00ba.:\u00b7\u0387\u055f\u05f4\u2018\u2024\u2027\ufe13\ufe52\ufe55\uff07\uff0e\uff1a"
text = Path(sys.argv[1], "DerivedCoreProperties.txt").read_text(encoding="utf-8")
if "17.0" not in text[:200]:
    raise SystemExit("DerivedCoreProperties.txt must come from Unicode 17.0.0.")
classes = [0] * 0x110000
for name, kind in (("Cased", FIXED), ("Changes_When_Casemapped", LETTER), ("Case_Ignorable", INSIDE)):
    for line in text.splitlines():
        codes, _, value = line.partition("#")[0].partition(";")
        if value.strip() == name:
            first, _, last = codes.strip().partition("..")
            for code in range(int(first, 16), int(last or first, 16) + 1):
                if kind != LETTER or classes[code] == FIXED:
                    classes[code] = kind
for code in [*map(ord, BREAKING), *range(0x2160, 0x2180), *range(0x24B6, 0x24EA), *range(0x1F130, 0x1F18A)]:
    classes[code] = 0
edges = [code << 2 | kind for code, kind in enumerate(classes) if code == 0 or kind != classes[code - 1]]
Path(__file__).with_name("capitals.bin").write_bytes(struct.pack(f"<{len(edges)}I", *edges))
