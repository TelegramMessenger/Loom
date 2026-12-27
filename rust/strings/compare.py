import argparse
import concurrent.futures
import itertools
import os
import random
import shutil
import struct
import subprocess
import unicodedata
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare which strings are equal and which comes first with == and < of Swift.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
parser.add_argument("--cases", type=int, default=1_000_000, help="random pairs of strings")
parser.add_argument("--seed", type=int, default=3947)
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
suffix = ".exe" if os.name == "nt" else ""
swift_program = out / f"swift-reference{suffix}"
rust_program = out / "target/release/examples" / f"compare{suffix}"
shutil.copy(crate / "compare.swift", out / "main.swift")
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-suppress-warnings", "-module-cache-path", out / "modules", "main.swift", "-o", swift_program],
               check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--locked", "-j", "4", "--manifest-path", crate / "Cargo.toml", "--example", "compare"],
               env=dict(os.environ, CARGO_TARGET_DIR=str(out / "target")), check=True)

new = {chr(c) for c in [*range(0x1ACF, 0x1ADE), *range(0x1AE0, 0x1AEC), 0x10EFA, 0x10EFB, 0x1E6E3, 0x1E6E6, 0x1E6EE, 0x1E6EF, 0x1E6F5]}
older = subprocess.check_output([swift_program, "age"], text=True).strip() == "older"
rng = random.Random(args.seed)
totals = {"pairs": 0, "equal": 0, "neither equal nor ordered": 0, "known differences of 34 new characters": 0}


def table(name, form):
    return list(struct.iter_unpack(form, (crate / "unicode" / f"{name}.bin").read_bytes()))


def answers(program, data):
    return subprocess.run([program], input=data, stdout=subprocess.PIPE, check=True).stdout.split()


def compare(pairs):
    def line(pair):
        return " ".join(",".join(f"{ord(c):x}" for c in text) for text in pair)
    data = "".join(line(pair) + "\n" for pair in pairs).encode()
    swift, rust = answers(swift_program, data), answers(rust_program, data)
    if not len(swift) == len(rust) == len(pairs):
        raise SystemExit(f"{len(pairs)} pairs, {len(swift)} answers of Swift, {len(rust)} of Rust")
    known = 0
    for pair, expected, result in zip(pairs, swift, rust):
        if expected != result:
            if not (older and new.intersection(*pair[:1]) | new.intersection(pair[1])):
                raise SystemExit(f"difference for {line(pair)}\nequal, less, greater, same key\nswift {expected.decode()}\nrust  {result.decode()}")
            known += 1
    return len(pairs), sum(a[:1] == b"1" for a in swift), swift.count(b"0000"), known


values = [chr(c) for c, in table("values", "<I")]
decomposed = {chr(c): "".join(values[start:start + length]) for c, start, length in table("indexes", "<IHB")}
marks = [chr(c) for c, _ in table("classes", "<IB")]
joined = [tuple(map(chr, row)) for row in table("pairs", "<3I")]
seconds = sorted({second for _, second, _ in joined})
apart = ["\u0f73", "\u0f75", "\u0f81"]


def every_character():
    for code in itertools.chain(range(0xD800), range(0xE000, 0x110000)):
        c = chr(code)
        yield c, decomposed.get(c, unicodedata.normalize("NFD", c))
        yield f"a{c}\u0323", f"a\u0323{c}"
        yield f"a{c}\u0301", f"\u00e1{c}"
        yield c, chr(rng.choice((0x41, 0xE9, 0x3B1, 0x4E00, 0xAC00, 0x1F600)))
    for first, second, whole in joined:
        yield first + second, whole
        yield first + second, whole + "a"
        yield f"{first}\u0334{second}", f"{whole}\u0334"
        yield f"{first}\u0301{second}", f"{whole}\u0301"
    for lead, vowel, tail in itertools.product(range(0x10FF, 0x1114), range(0x1160, 0x1177), range(0x11A6, 0x11C4)):
        text = chr(lead) + chr(vowel) + chr(tail)
        yield text, unicodedata.normalize("NFC", text)
        yield text, unicodedata.normalize("NFC", text[:2]) + text[2]


def every_place():
    letters = ["a", "b", "\u00e9", "e\u0301", "\u0439", "\u0438\u0306", "\u1ebf", "e\u0302\u0301", "\uac01", "\u1100\u1161\u11a8", "\uf900", "\u8c48", "\u0915\u094d", ""]
    for filler, (a, b) in itertools.product(["k", "\u044f", "\u6839"], itertools.product(letters, repeat=2)):
        for length in range(140 // len(filler.encode())):
            yield filler * length + a, filler * length + b
            yield a + filler * length + b, b + filler * length + a


def character():
    kind = rng.random()
    if kind < 0.3:
        return rng.choice(marks)
    if kind < 0.5:
        return rng.choice(list_of_decomposed)
    if kind < 0.65:
        return rng.choice(joined)[0]
    if kind < 0.75:
        return rng.choice(seconds)
    if kind < 0.85:
        return chr(rng.choice((rng.randrange(0xAC00, 0xD7A4), rng.randrange(0x1100, 0x1113), rng.randrange(0x1161, 0x1176), rng.randrange(0x11A7, 0x11C3))))
    if kind < 0.93:
        return chr(rng.randrange(0x20, 0x7F))
    if kind < 0.95:
        return rng.choice(apart)
    return chr(rng.choice((rng.randrange(0x80, 0xD800), rng.randrange(0xE000, 0x110000))))


def spread(text):
    return "".join(decomposed.get(c, c) if rng.random() < 0.7 else c for c in text)


def shuffled(text):
    place = rng.randrange(len(text))
    return text[:place] + text[place:place + 2][::-1] + text[place + 2:]


def random_pairs():
    for i in range(args.cases):
        a = "".join(character() for _ in range(rng.randrange(1, 9)))
        b = [spread, shuffled, lambda text: text[:-1] + character(), lambda text: unicodedata.normalize("NFC", text),
             lambda text: spread(text) + character(), lambda text: "".join(character() for _ in range(rng.randrange(5)))][i % 6](a)
        yield (a, b) if i % 7 else ("long and equal " * 5 + a, "long and equal " * 5 + b)


list_of_decomposed = list(decomposed)
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    source = itertools.chain(every_character(), every_place(), random_pairs())
    while group := [batch for batch in (list(itertools.islice(source, 100_000)) for _ in range(4)) if batch]:
        for counts in pool.map(compare, group):
            for name, count in zip(totals, counts):
                totals[name] += count
print(", ".join(f"{count} {name}" for name, count in totals.items()) + ", zero other differences")
