import argparse
import subprocess
from pathlib import Path

REFERENCE = r"""
import Foundation

struct Random {
    var state: UInt64
    mutating func below(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(limit))
    }
    mutating func cells(_ count: Int, walls: Int, kinds: Int) -> [UInt8] {
        (0..<count).map { _ in below(100) < walls ? 255 : UInt8(below(kinds)) }
    }
}

let finder = LoomGridPathfinder()
var random = Random(state: 0x9E37_79B9_7F4A_7C15), path: [SIMD2<Int32>] = []
if CommandLine.arguments.count > 1, let count = Int(CommandLine.arguments[1]) {
    for index in 0..<count {
        let side = index % 500 == 0 ? 300 : 24
        let width = random.below(side) + 1, height = random.below(side) + 1
        let walls = random.below(60), kinds = [1, 4, 255][random.below(3)]
        var cells = random.cells(width * height, walls: walls, kinds: kinds)
        if random.below(50) == 0 { cells.removeLast() }
        func point() -> SIMD2<Int32> { let x = random.below(width + 2) - 1; return [Int32(x), Int32(random.below(height + 2) - 1)] }
        let from = point(), to = point()
        let diagonal = random.below(4) != 0, smooth = random.below(2) == 0
        let limit = random.below(5) == 0 ? random.below(60) - 3 : 1 << 20
        let found = finder.findPath(width: width, height: height, blocked: cells, from: from, to: to, diagonal: diagonal, smooth: smooth, maxExpanded: limit, into: &path)
        let clear = LoomGridPathfinder.lineIsClear(width: width, height: height, blocked: cells, from: from, to: to)
        print("\(index) \(width) \(height) \(found) \(clear) \(finder.lastExpanded)" + path.map { " \($0.x),\($0.y)" }.joined())
    }
} else {
    for (side, walls, kinds, runs) in [(1024, 25, 3, 60), (1024, 10, 1, 60), (256, 30, 1, 1000), (64, 20, 3, 20000), (16, 20, 1, 400_000)] {
        var cells = random.cells(side * side, walls: walls, kinds: kinds)
        cells[0] = 0
        cells[cells.count - 1] = 0
        let finder = LoomGridPathfinder(), end = SIMD2<Int32>(repeating: Int32(side - 1))
        let times = (0..<runs).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            _ = finder.findPath(width: side, height: side, blocked: cells, from: [0, 0], to: end, smooth: true, into: &path)
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
        }.sorted()
        print("\(side) \(walls) \(kinds) \(finder.lastExpanded) \(times[runs / 2]) \(times[runs * 99 / 100])")
    }
}
"""

parser = argparse.ArgumentParser(description="Compare the Rust and the Swift path finding: every answer, then the time.")
parser.add_argument("out", type=Path, help="directory for the Swift reference program")
parser.add_argument("--cases", type=int, default=60000)
arguments = parser.parse_args()
crate = Path(__file__).resolve().parent
arguments.out.mkdir(parents=True, exist_ok=True)
main, swift = arguments.out / "main.swift", arguments.out / "reference"
main.write_text(REFERENCE)
subprocess.run(["swiftc", "-O", crate.parents[1] / "Sources/LoomGame/GridPath.swift", main, "-o", swift], check=True)
rust = ["cargo", "run", "--quiet", "--release", "--manifest-path", crate / "Cargo.toml", "--example", "compare", "--"]


def lines(program, *options):
    return subprocess.run([*program, *options], text=True, capture_output=True, check=True).stdout.splitlines()


old, new = lines([swift], str(arguments.cases)), lines(rust, str(arguments.cases))
if len(old) != arguments.cases or len(new) != arguments.cases:
    raise SystemExit("A version stopped too early")
for expected, actual in zip(old, new):
    if expected != actual:
        raise SystemExit(f"Swift: {expected}\nRust:  {actual}")
found = sum(line.split()[3] == "true" for line in old)
print(f"{len(old)} maps, {found} with a path, no difference")
print("side  walls  kinds  expanded   Swift us   Rust us  times   Swift 99%  Rust 99%")
for before, after in zip(lines([swift]), lines(rust)):
    (side, walls, kinds, expanded, typical, slow), (*_, count, new_typical, new_slow) = before.split(), after.split()
    if expanded != count:
        raise SystemExit("The measured searches differ")
    typical, slow, new_typical, new_slow = map(float, (typical, slow, new_typical, new_slow))
    print(f"{side:>4} {walls:>5}% {kinds:>6} {expanded:>9} {typical:>10.2f} {new_typical:>9.2f} {typical / new_typical:>6.2f} {slow:>11.2f} {new_slow:>9.2f}")
