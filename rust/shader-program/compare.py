import argparse
import base64
from collections import Counter
import itertools
import os
from pathlib import Path
import random
import sys
import subprocess
from corpus import documents, fixtures, root, sources

crate = Path(__file__).resolve().parent
exe = ".exe" if os.name == "nt" else ""


def build(out, scratch):
    env = dict(os.environ, LOOM_PORTABLE="1")
    cmd = ["swift", "build", "-c", "release", "--build-system", "native", "--disable-automatic-resolution",
           "-j", "8", "-Xswiftc", "-enable-testing", "--scratch-path", scratch, "--target", "LoomCompiler"]
    if sys.platform == "linux":
        cmd += ["-Xswiftc", "-use-ld=lld"]
    subprocess.run(cmd, cwd=root, env=env, check=True)
    products = Path(subprocess.check_output(cmd + ["--show-bin-path"], cwd=root, env=env).decode().strip())
    code = (crate / "reference.swift").read_text(encoding="utf-8") + "\n" + fixtures()
    (out / "main.swift").write_text(code, encoding="utf-8")
    modules = ["LoomCompiler", "LoomCore", "LoomCoreAnimation", "LoomGeometry", "LoomGame", "LoomSIMD",
               "LoomPortableSIMD", "LoomWireBytes", "LoomTiledImport", "LoomAsepriteImport"]
    objects = [p for name in modules for p in (products / (name + ".build")).glob("*.o")]
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "loom", "-I", products / "Modules",
                    out / "main.swift", *objects, "-o", out / ("swift" + exe)], cwd=root, check=True)
    subprocess.run(["cargo", "build", "-j", "8", "--release", "--example", "compare", "--target-dir", out / "target"], cwd=crate, check=True)


def corpus(swift):
    records = subprocess.check_output([swift, "corpus"], cwd=root).splitlines()
    for line in records:
        tag, data = line.split()
        yield tag.decode(), base64.b64decode(data)
    for item, data in sources(swift, list(documents())):
        if data:
            yield "document", data


def damaged(programs):
    rng = random.Random(0x54ADE)
    ordered = sorted(set(programs), key=lambda b: (len(b), b))
    for p in ordered[:4]:
        for n in range(len(p)):
            for byte in range(256):
                if byte != p[n]:
                    yield "byte", p[:n] + bytes([byte]) + p[n+1:]
    for p in ordered[:12] + ordered[len(ordered)//2:len(ordered)//2+2] + ordered[-1:]:
        for n in range(len(p)):
            yield "cut", p[:n]
    for _ in range(6000):
        b = bytearray(rng.choice(ordered))
        for _ in range(rng.randint(1, 5)):
            b[rng.randrange(len(b))] ^= rng.randint(1, 255)
        yield "random damage", bytes(b)


def compare(swift, rust, cases):
    counts = Counter()
    accepted = Counter()
    start = 0
    while batch := list(itertools.islice(cases, 1024)):
        left = subprocess.check_output([swift, "decode"], input=b"".join(base64.b64encode(p) + b"\n" for _, p in batch))
        right = subprocess.check_output([rust, "decode"], input=b"".join(p.hex().encode() + b"\n" for _, p in batch))
        for i, ((tag, data), a, b) in enumerate(zip(batch, left.splitlines(), right.splitlines(), strict=True)):
            counts[tag] += 1
            if not a.startswith(b"!"):
                work, encoded = a.split()
                canonical = base64.b64decode(encoded)
                if tag in ("test", "random", "document") and data != canonical:
                    raise ValueError(f"noncanonical {tag} {start+i}")
                a = work + b" " + canonical.hex().encode()
                accepted[tag] += 1
            if a != b:
                pos = next((k for k, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                around = slice(max(0, pos-30), pos+80)
                raise ValueError(f"{tag} {start+i} {data[:100].hex()} at output byte {pos}: "
                                 f"Swift {a[around]!r}, Rust {b[around]!r}")
        start += len(batch)
    print("Decode, validation, work and bytes", sum(counts.values()), dict(counts), "accepted", dict(accepted))
    if accepted["random"] < 1000 or accepted["test"] < 75 or accepted["document"] < 25:
        raise ValueError("missing shader fixtures")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--scratch", type=Path)
    parser.add_argument("--no-build", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    if not args.no_build:
        build(out, (args.scratch or out / "build").resolve())
    swift, rust = out / ("swift" + exe), out / "target/release/examples" / ("compare" + exe)
    cases = list(corpus(swift))
    programs = [p for tag, p in cases if tag in ("test", "document", "random")]
    compare(swift, rust, itertools.chain(cases, damaged(programs)))


if __name__ == "__main__":
    main()
