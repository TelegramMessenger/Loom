import argparse
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust and the Swift version: every answer, then the time.")
parser.add_argument("out", type=Path, help="directory for the Swift reference programs")
parser.add_argument("--part", choices=["grid", "nav"], help="only the path finding on cells or only the navigation grid")
parser.add_argument("--maps", type=int, default=60000, help="random maps for the path finding on cells")
parser.add_argument("--grids", type=int, default=3000, help="random navigation grids")
parser.add_argument("--seed", type=int, default=1, help="start of the random navigation grids")
arguments = parser.parse_args()
crate = Path(__file__).resolve().parent
arguments.out.mkdir(parents=True, exist_ok=True)


def programs(part, *sources):
    folder = arguments.out / part
    folder.mkdir(exist_ok=True)
    main, swift, name = folder / "main.swift", folder / "reference", f"compare_{part}"
    main.write_text((crate / f"reference/{part}.swift").read_text())
    files = [crate.parents[1] / f"Sources/LoomGame/{source}.swift" for source in sources]
    subprocess.run(["swiftc", "-O", *files, main, "-o", swift], check=True)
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


def compare_nav():
    swift, rust = programs("nav", "NavGrid", "GridPath")
    old = same(swift, rust, arguments.grids, arguments.seed)
    kinds = [line.split()[0] for line in old]
    counted = ", ".join(f"{kinds.count(kind)} {kind}" for kind in ("update", "path", "reachable", "free", "clearance"))
    print(f"{arguments.grids} navigation grids, {counted}, no difference")
    print("scene        Swift us    Rust us  times  Swift worst   Rust worst")
    for before, after in zip(lines(swift, "all", 1), lines(rust, "all", 1), strict=True):
        name, old, old_slow = before.split()
        new, new_slow = map(float, after.split()[1:])
        print(f"{name:<10} {float(old):>10.1f} {new:>10.1f} {float(old) / new:>6.2f} {float(old_slow):>12.1f} {new_slow:>12.1f}")


if arguments.part != "nav":
    compare_grid()
if arguments.part != "grid":
    compare_nav()
