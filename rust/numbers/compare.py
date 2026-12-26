import argparse
import itertools
import os
import random
import struct
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description="Give Rust and Swift the same numbers and compare every bit of the 14 operators, the negation and the 10 functions.")
parser.add_argument("out", type=Path, help="directory for build products and the Swift reference driver")
parser.add_argument("--cases", type=int, default=1_000_000, help="random cases after the table of edges")
parser.add_argument("--seed", type=int, default=3947)
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
root = crate.parents[1]
suffix = ".exe" if os.name == "nt" else ""
swift_program = out / f"swift-reference{suffix}"
rust_program = out / "target/release/examples" / f"compare{suffix}"
NAMES = "+ - * / % == != < <= > >= && || ?? negation abs round floor ceil sin cos tan atan2 pow sqrt".split()
TWO = {*range(14), NAMES.index("atan2"), NAMES.index("pow")}


def cargo(*arguments):
    subprocess.run(["cargo", "build", "--release", "--locked", "-j", "4", *arguments], env=dict(os.environ, CARGO_TARGET_DIR=str(out / "target")), check=True)


def build():
    cargo("--manifest-path", root / "rust/bridge/Cargo.toml")
    cargo("--manifest-path", crate / "Cargo.toml", "--example", "compare")
    swiftc = os.environ.get("SWIFTC", "swiftc")
    flags = ["-O", "-swift-version", "5", "-package-name", "loom", "-module-cache-path", out / "modules", "-I", out, "-I", root / "rust/bridge/include"]
    if sys.platform == "darwin":
        found = subprocess.run(["xcrun", "--find", "swiftc"], check=True, capture_output=True, text=True).stdout.strip()
        flags += ["-Xlinker", "-rpath", "-Xlinker", Path(found).parents[1] / "lib" / "swift-6.2" / "macosx"]
    system = ["-lntdll", "-luserenv", "-lws2_32", "-ldbghelp"] if os.name == "nt" else []
    libraries = []
    for name in ("LoomBridge", "LoomGeometry", "LoomWireBytes", "LoomPortableSIMD", "LoomSIMD", "LoomGame", "LoomCoreAnimation", "LoomCore"):
        library = out / (f"{name}.lib" if os.name == "nt" else f"lib{name}.a")
        listing = out / f"{name}.sources"
        listing.write_text("".join(f'"{path.as_posix()}"\n' for path in sorted((root / "Sources" / name).rglob("*.swift"))))
        subprocess.run([swiftc, *flags, "-wmo", "-num-threads", "4", "-parse-as-library", "-static", "-emit-library", "-emit-module",
                        "-module-name", name, "-emit-module-path", out / f"{name}.swiftmodule", f"@{listing}", "-o", library], check=True, cwd=out)
        libraries.insert(0, library)
    subprocess.run([swiftc, *flags, crate / "compare.swift", "-module-name", "Reference", "-parse-as-library", *libraries, "-L", out / "target/release", "-lloom_bridge", *system, "-o", swift_program],
                   check=True, cwd=out)


def number(value):
    if value is None:
        return bytes(9)
    kind, form = {bool: (1, "<Q"), int: (2, "<q"), float: (3, "<d")}[type(value)]
    return bytes([kind]) + struct.pack(form, value)


def shown(data):
    return struct.unpack("<" + "Q?qd"[data[0]] + "7x" * (data[0] == 1), data[1:])[0] if data[0] else None


WHOLE = [0, 1, -1, 2, -2, 3, -7, 10, 18, 19, 39, 40, 62, 63, 64, 2**31, 2**32, 2**53, 2**53 + 1, -2**53 - 1, 2**62, 2**63 - 1, 2**63 - 2, -2**63, -2**63 + 1, 3037000500]
REAL = [0.0, -0.0, 0.5, -0.5, 1.0, -1.5, 2.5, 3.0, 0.49999999999999994, 2.0**52 + 0.5, 2.0**53, 9e15, 9.2e18, -9.2e18, 2.0**63, -2.0**63, 2.0**63 - 1024, 1e300,
        5e-324, 1.7976931348623157e308, float("inf"), float("-inf"), float("nan")]
EDGES = [None, False, True, *WHOLE, *REAL]
rng = random.Random(args.seed)


def picked(near):
    kind = rng.randrange(8)
    if kind == 0:
        return rng.choice(EDGES)
    if kind == 1:
        return rng.randrange(-100, 100)
    if kind == 2:
        return rng.randrange(-2**63, 2**63) >> rng.randrange(64)
    if kind == 3:
        return rng.randrange(-400, 400) / 4
    if kind == 4:
        return struct.unpack("<d", rng.randbytes(8))[0]
    if kind == 5:
        return rng.uniform(-1, 1) * 2.0 ** rng.randrange(-10, 66)
    if type(near) is int:
        return float(near) if kind == 6 else max(-2**63, min(2**63 - 1, near + rng.randrange(-2, 3)))
    return int(near) if type(near) is float and abs(near) < 2.0**63 else rng.randrange(70)


def cases():
    for op in range(len(NAMES)):
        for a, b in itertools.product(EDGES, EDGES if op in TWO else [None]):
            yield bytes([op]) + number(a) + number(b)
    for _ in range(args.cases):
        a = picked(None)
        yield bytes([rng.randrange(len(NAMES))]) + number(a) + number(picked(a))


build()
data = b"".join(cases())
(out / "cases").write_bytes(data)
answers = []
for name, program in (("swift", swift_program), ("rust", rust_program)):
    subprocess.run([program, out / "cases", out / name], check=True)
    answers.append((out / name).read_bytes())
count = len(data) // 19
if not len(answers[0]) == len(answers[1]) == count * 9:
    raise SystemExit(f"{count} cases, {len(answers[0]) // 9} answers of Swift, {len(answers[1]) // 9} of Rust")
different = [at for at in range(count) if answers[0][at * 9:at * 9 + 9] != answers[1][at * 9:at * 9 + 9]]
for at in different[:20]:
    case = data[at * 19:at * 19 + 19]
    swift, rust = (shown(answer[at * 9:at * 9 + 9]) for answer in answers)
    print(f"{NAMES[case[0]]}  {shown(case[1:10])!r}  {shown(case[10:])!r}  swift {swift!r}  rust {rust!r}")
if different:
    raise SystemExit(f"{len(different)} of {count} cases differ")
print(f"{count} cases, zero differences")
