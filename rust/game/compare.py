import argparse
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust and the Swift version: every answer, then the time.")
parser.add_argument("out", type=Path, help="directory for the Swift reference programs")
parser.add_argument("--part", choices=["grid", "nav", "mesh"], help="only one part")
parser.add_argument("--maps", type=int, default=60000, help="random maps for the path finding on cells")
parser.add_argument("--grids", type=int, default=3000, help="random navigation grids")
parser.add_argument("--meshes", type=int, default=40000, help="random navigation meshes")
parser.add_argument("--seed", type=int, default=1, help="start of the random navigation grids and meshes")
arguments = parser.parse_args()
crate = Path(__file__).resolve().parent
arguments.out.mkdir(parents=True, exist_ok=True)


def copied(folder, source):
    text = (crate.parents[1] / f"Sources/LoomGame/{source}.swift").read_text()
    copy = folder / f"{source}.swift"
    copy.write_text(text.replace("import LoomSIMD\n", "import simd\n" if sys.platform == "darwin" else ""))
    return copy


def programs(part, *sources):
    folder = arguments.out / part
    folder.mkdir(exist_ok=True)
    main, swift, name = folder / "main.swift", folder / "reference", f"compare_{part}"
    main.write_text((crate / f"reference/{part}.swift").read_text())
    files = [copied(folder, source) for source in sources]
    if part == "mesh" and sys.platform != "darwin":
        files += (crate.parents[1] / "Sources/LoomPortableSIMD").glob("*.swift")
    subprocess.run(["swiftc", "-O", "-wmo", *files, main, "-o", swift], check=True)
    cargo = ["cargo", "run", "--quiet", "--release", "--manifest-path", crate / "Cargo.toml", "--example", name, "--"]
    return [swift], cargo


def lines(program, *options):
    command = [*program, *map(str, options)]
    return subprocess.run(command, text=True, stdout=subprocess.PIPE, check=True).stdout.splitlines()


def same(swift, rust, *options):
    old, new = lines(swift, *options), lines(rust, *options)
    for number, (expected, actual) in enumerate(zip(old, new), 1):
        if expected != actual:
            raise SystemExit(f"Line {number}\nSwift: {expected}\nRust:  {actual}")
    if len(old) != len(new) or not old:
        raise SystemExit("A version stopped too early")
    return old


def compare_grid():
    swift, rust = programs("grid", "GridPath")
    old = same(swift, rust, arguments.maps)
    found = sum(line.split()[3] == "true" for line in old)
    print(f"{len(old)} maps, {found} with a path, no difference")
    print("side  walls  kinds  expanded   Swift us   Rust us  times   Swift 99%  Rust 99%")
    for before, after in zip(lines(swift), lines(rust), strict=True):
        (side, walls, kinds, expanded, *old_times), (*_, count, new, new_slow) = before.split(), after.split()
        if expanded != count:
            raise SystemExit("The measured searches differ")
        (old, old_slow), new, new_slow = map(float, old_times), float(new), float(new_slow)
        print(f"{side:>4} {walls:>5}% {kinds:>6} {expanded:>9} {old:>10.2f} {new:>9.2f} {old / new:>6.2f} {old_slow:>11.2f} {new_slow:>9.2f}")


def table(swift, rust):
    print("scene              Swift us    Rust us  times  Swift worst   Rust worst")
    for before, after in zip(lines(swift, "all", 1), lines(rust, "all", 1), strict=True):
        name, old, old_slow = before.split()
        new, new_slow = map(float, after.split()[1:])
        print(f"{name:<16} {float(old):>10.1f} {new:>10.1f} {float(old) / new:>6.2f} {float(old_slow):>12.1f} {new_slow:>12.1f}")


def compare_nav():
    swift, rust = programs("nav", "NavGrid", "GridPath")
    old = same(swift, rust, arguments.grids, arguments.seed)
    kinds = [line.split()[0] for line in old]
    counted = ", ".join(f"{kinds.count(kind)} {kind}" for kind in ("update", "path", "reachable", "free", "clearance"))
    print(f"{arguments.grids} navigation grids, {counted}, no difference")
    table(swift, rust)


def compare_mesh():
    swift, rust = programs("mesh", "NavMesh")
    old = same(swift, rust, arguments.meshes, arguments.seed)
    kinds = [line.split()[0] for line in old]
    counted = ", ".join(f"{kinds.count(kind)} {kind}" for kind in ("path", "nearest", "at"))
    print(f"{arguments.meshes} navigation meshes, {counted}, no difference")
    table(swift, rust)


for part, compare in (("grid", compare_grid), ("nav", compare_nav), ("mesh", compare_mesh)):
    if arguments.part in (None, part):
        compare()
