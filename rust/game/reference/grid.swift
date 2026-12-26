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
