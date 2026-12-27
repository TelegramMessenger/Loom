import struct
import sys
from pathlib import Path

CLASSES = {
    "Control": 1, "CR": 1, "LF": 1, "Extend": 2, "ZWJ": 2, "SpacingMark": 3, "Prepend": 4,
    "Extended_Pictographic": 5, "InCB; Consonant": 6,
}
ucd = Path(sys.argv[1])
classes = [0] * 0x110000
for name in ("auxiliary/GraphemeBreakProperty.txt", "emoji/emoji-data.txt", "DerivedCoreProperties.txt"):
    text = (ucd / name).read_text(encoding="utf-8")
    if "17.0" not in text[:500]:
        raise SystemExit(f"{name} must come from Unicode 17.0.0.")
    for line in text.splitlines():
        codes, _, value = line.partition("#")[0].partition(";")
        if kind := CLASSES.get(value.strip()):
            first, _, last = codes.strip().partition("..")
            for code in range(int(first, 16), int(last or first, 16) + 1):
                classes[code] = kind
edges = [code << 3 | kind for code, kind in enumerate(classes) if code == 0 or kind != classes[code - 1]]
Path(__file__).with_name("characters.bin").write_bytes(struct.pack(f"<{len(edges)}I", *edges))
