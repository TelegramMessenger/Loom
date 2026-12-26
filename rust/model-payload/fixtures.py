from pathlib import Path
import math
import struct

def words(*values):
    return struct.pack("<" + "I"*len(values), *values)

def name(text):
    data = text.encode()
    return words(len(data)) + data

def animation_header(count):
    mesh = words(1, 1, 0, 0xffffffff, 0, 0, 0, 0, 0, 0)
    return words(0x334d4754, 2, 0, 0, 1, 1, count, 0) + mesh

def joint(rotation):
    matrix = [int(i % 5 == 0) for i in range(16)]
    return name("根") + words(0xffffffff) + struct.pack("<26f", 0, 0, 0, *rotation, 1, 1, 1, *matrix)

def clip(text):
    return name(text) + words(0, 0, 0)

new_in_swift_6_4 = [*range(0x1acf, 0x1ade), *range(0x1ae0, 0x1aec), 0x10efa, 0x10efb, 0x1e6e3, 0x1e6e6, 0x1e6ee, 0x1e6ef, 0x1e6f5]

def rig_cases():
    identity = joint((0, 0, 0, 1))
    for count in (0, 1, 16, 17, 64, 65):
        yield animation_header(count) + identity + b"".join(clip(f"clip{i}") for i in range(count))
    for value in ("", "a\0b", "metal/blue", "\ufeffwalk", "x"*128, "x"*129, "x"*256, "x"*257):
        yield animation_header(2) + identity + clip("walk") + clip(value)
    for limit in (0.96, 1.04):
        for base in (0.0, 0.125, 0.25, 0.375):
            last = math.sqrt(limit - 3*base**2)
            bits, = struct.unpack("<I", struct.pack("<f", last))
            for step in range(-3, 4):
                last, = struct.unpack("<f", words(bits + step))
                for rotation in [(base,base,base,last),(last,base,base,base),(base,last,base,base)]:
                    yield animation_header(0) + joint(rotation)
    with_names = animation_header(2) + identity
    folder = Path(__file__).resolve().parents[1] / "strings/unicode"
    values = [chr(c) for c, in struct.iter_unpack("<I", (folder/"values.bin").read_bytes())]
    for c, start, length in struct.iter_unpack("<IHB", (folder/"indexes.bin").read_bytes()):
        yield with_names + clip(chr(c)) + clip("".join(values[start:start+length]))
    for c, combining in struct.iter_unpack("<IB", (folder/"classes.bin").read_bytes()):
        if c in new_in_swift_6_4:
            continue
        mark = chr(c)
        other = "\u0334" if combining == 230 else "\u0301"
        yield with_names + clip("z"+mark+other) + clip("z"+other+mark)
    for first, second in [("가","가"), ("각","각"), ("힣","힣"), ("A","Ａ"), ("fi","ﬁ")]:
        yield with_names + clip(first) + clip(second)
