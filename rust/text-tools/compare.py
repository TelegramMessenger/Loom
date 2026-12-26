import argparse
import concurrent.futures
import os
import random
import re
import shutil
import struct
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust and Swift text tools: the same places, texts and bits of every number.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
parser.add_argument("tools", nargs="*", help="links, or nothing for all")
parser.add_argument("--cases", type=int, default=60_000, help="random inputs for each tool")
parser.add_argument("--seed", type=int, default=3953)
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
repo = crate.parents[1]
core = repo / "Sources/LoomCore"
suffix = ".exe" if os.name == "nt" else ""
swift_program = out / f"swift-reference{suffix}"
rust_program = out / "target/release/examples" / f"compare{suffix}"
rng = random.Random(args.seed)


def build():
    shutil.copy(crate / "compare.swift", out / "main.swift")
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-wmo", "-suppress-warnings", "-module-cache-path", out / "modules",
                    core / "LinkScanner.swift", "main.swift", "-o", swift_program], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--offline", "-j", "4", "--manifest-path", crate / "Cargo.toml", "--example", "compare"],
                   env=dict(os.environ, CARGO_TARGET_DIR=str(out / "target")), check=True)


def results(lines):
    text = "\n".join(lines) + "\n"

    def answers(program):
        run = subprocess.run([program], input=text, text=True, capture_output=True)
        if run.returncode or run.stdout.count("\n") != len(lines):
            raise SystemExit(f"{program.name} stopped after {run.stdout.count(chr(10))} of {len(lines)} inputs: {run.stderr[-2000:]}")
        return run.stdout.splitlines()
    with concurrent.futures.ThreadPoolExecutor() as pool:
        return zip(lines, *pool.map(answers, (swift_program, rust_program)))


def compare(name, lines):
    lines = list(dict.fromkeys(lines))
    filled = 0
    for line, swift, rust in results(lines):
        if swift != rust:
            raise SystemExit(f"{name} differs\ninput {line}\nswift {swift}\nrust  {rust}")
        filled += any(character.isdigit() for character in swift)
    print(f"{name}: {len(lines)} inputs, {filled} with a result, zero differences", flush=True)


def utf16(text):
    if isinstance(text, str):
        text = struct.unpack(f"<{len(text.encode('utf-16-le')) // 2}H", text.encode("utf-16-le"))
    return "".join(f"{unit:04x}" for unit in text)


def scalars():
    return [chr(value) for value in range(0x110000) if not 0xD800 <= value < 0xE000]


def unknown(name, lines_for):
    def differing(groups):
        pairs = [(group, line) for group in groups for line in lines_for(group)]
        return list(dict.fromkeys(group for (group, _), (_, swift, rust) in zip(pairs, results([line for _, line in pairs])) if swift != rust))
    everything = "".join(scalars())
    blocks = differing([everything[start:start + 256] for start in range(0, len(everything), 256)])
    found = differing([character for block in blocks for character in block])
    ages = [age for _, age, _ in results([f"age {ord(character):x}" for character in found])] if found else []
    for character, age in zip(found, ages):
        if age != "new":
            raise SystemExit(f"{name} differs for U+{ord(character):04X}, which this Swift knows")
    print(f"{name}: all {len(everything)} characters, {len(found)} of them newer than one of the two Unicode versions or private to the system")
    return set(found)


def test_strings():
    found = []
    for folder in ("LoomTests", "LoomUIPortableTests"):
        for path in sorted((repo / "Tests" / folder).glob("*.swift")):
            if re.search("Markdown|LinkScanner|TextMorph|CounterRoll|UTF16Text|RichLabel|LabelSpan", path.name):
                for literal in re.findall(r'"((?:[^"\\\n]|\\.)*)"', path.read_text()):
                    literal = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda match: chr(int(match[1], 16)), literal)
                    literal = re.sub(r"\\\([^()]*(?:\([^()]*\)[^()]*)*\)", "1", literal)
                    found.append(re.sub(r"\\(.)", lambda match: {"n": "\n", "t": "\t", "r": "\r", "0": "\0"}.get(match[1], match[1]), literal))
    if len(found) < 1000:
        raise SystemExit("Expected the texts of the Swift tests")
    return list(dict.fromkeys(found))


def mixed(parts, longest, skip):
    text = "".join(rng.choice(parts) for _ in range(rng.randrange(1, longest)))
    if rng.random() < 0.3:
        place = rng.randrange(len(text) + 1)
        text = text[:place] + rng.choice(everyday if rng.random() < 0.7 else anything) + text[place:]
    return "".join(character for character in text if character not in skip)


def damaged(text):
    units = list(struct.unpack(f"<{len(text.encode('utf-16-le')) // 2}H", text.encode("utf-16-le")))
    for _ in range(rng.randrange(1, 4)):
        if units:
            place = rng.randrange(len(units))
            units[place:place + rng.randrange(2)] = [rng.choice([0xD800, 0xDBFF, 0xDC00, 0xDFFF, 0xD83D, 0xDC4D, 0, 0xFFFF, rng.randrange(65536)])] * rng.randrange(2)
    return units


def link_lines():
    skip = unknown("characters in links", lambda text: ["links " + utf16(" ".join(
        f"a{c}b.com {c}.com a{c}.com x@{c}a.com {c}@a.com a{c}{c}1.рф https://{c} mailto:{c}@a.com a.com{c} a.com/{c}" for c in text))])
    parts = ["https://example.com/a", "t.me/durov", "person@example.com", "пример.рф", "http://", "https://", "HTTPS://", "ftp://", "tg://", "x://", "://", "mailto:", "MailTo:", "www.", "WWW.", "a", "b1", "example", "Example", ".com", ".COM", ".Com",
             ".org", ".рф", ".भारत", ".ไทย", ".مصر", ".unknown", ".pdf", ".de", ".", ".", "..", "@", "@", ":", ":8080", ":123456", ":1234567", "/", "/path", "?q=1", "#x", "-", "_", "+", "%20", "&", "'",
             "(", ")", "[", "]", "{", "}", ",", ";", "!", "…", "’", " ", "\n", "\u00A0", "\u200B", "\u200D", "<", ">", "\"", "«", "»", "`", "пример", "ü", "u\u0308", "\u0301", "か\u3099", "例え", "日本語",
             "𐓘𐓻", "मराठी", "\u0903", "ไทย", "שלום", "مثال", "\u061F", "\u0964", "\u05C3", "한국", "👍", "🏽", "👨\u200D👩", "🇺🇦", "\uFE0F", "0", "٣", "१", "𝟘", "ß", "ﬁ", "\u034F", "\u2028", "\u3000", "。", "."]
    texts = [text for text in test_strings() if not skip.intersection(text)]
    texts += [mixed(parts, 14, skip) for _ in range(args.cases)] + [mixed(texts, 4, skip) for _ in range(args.cases // 4)]
    texts += ["a." * 5000, "a@" * 5000, "a+" * 5000 + "@", "a例" * 5000 + ".com", "(" * 5000 + "https://a.com/" + "(" * 5000 + ")" * 5000, "https://a.com/" * 2000, "mailto:(" * 2000, "mailto:a@b.com," * 2000]
    skipped = {ord(character) for character in skip}
    broken = [units for units in (damaged(text) for text in texts[:args.cases // 2]) if not skipped.intersection(units)]
    for units in [utf16(text) for text in texts] + [utf16(units) for units in broken]:
        yield "links " + units
        length = len(units) // 4
        if length < 200:
            start = rng.randrange(length + 1)
            yield f"tail {start} {rng.randrange(start, length + 1)} {units}"


build()
everyday = [chr(value) for value in range(0x20, 0x3100)] + list("👍🏽🇺🇦👩💻")
anything = scalars()
tools = {"links": link_lines}
for name in args.tools or tools:
    compare(name, tools[name]())
