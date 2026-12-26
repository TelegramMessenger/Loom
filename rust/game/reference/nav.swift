import Foundation

struct Random {
    var state: UInt64
    mutating func below(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(limit))
    }
    mutating func between(_ low: Float, _ high: Float) -> Float { low + (high - low) * (Float(below(1_000_000)) / 1_000_000) }
}

struct Area {
    let x: Float, z: Float, width: Float, depth: Float, cell: Float
    func grid(_ limit: Int) -> LoomNavGrid? { LoomNavGrid(originX: x, originZ: z, sizeX: width, sizeZ: depth, cell: cell, maxCells: limit) }
    func point(_ random: inout Random, _ margin: Float) -> SIMD2<Float> {
        let px = random.between(x - margin, x + width + margin)
        return [px, random.between(z - margin, z + depth + margin)]
    }
    func shape(_ random: inout Random, _ size: Float) -> LoomNavShape? {
        let p = point(&random, cell * 2)
        if random.below(2) == 0 { return LoomNavShape(circleX: p.x, z: p.y, radius: random.between(0.05, size) * cell) }
        let width = random.between(0.05, size * 3) * cell, depth = random.between(0.05, size) * cell
        let degrees = [0, 0, 90, 180, 270, 45, -30, random.between(-400, 400)][random.below(8)]
        return LoomNavShape(boxX: p.x, z: p.y, width: width, depth: depth, degrees: degrees)
    }
}

func text(_ points: [SIMD2<Float>]) -> String { points.map { " \($0.x.bitPattern),\($0.y.bitPattern)" }.joined() }

func answers(_ count: Int, _ seed: UInt64) {
    var random = Random(state: seed)
    let broken: [Float] = [.nan, .infinity, -.infinity, 1e6, -1e6, 1e7, 0, -1]
    for index in 0..<count {
        let side: Float = index % 1000 == 7 ? 600 : index % 100 == 0 ? 280 : 34
        let cell = [0.1, 0.25, 0.3, 0.5, 0.7, 1, 1, 3][random.below(8)] as Float
        let origins: [Float] = [0, -8, 13.37, 50_000]
        let x = origins[random.below(4)], z = origins[random.below(4)]
        let width = random.between(side == 600 ? 400 : 0.1, side) * cell, depth = random.between(side == 600 ? 400 : 0.1, side) * cell
        let area = Area(x: x, z: z, width: width, depth: depth, cell: random.below(100) == 0 ? broken[random.below(8)] : cell)
        guard let grid = area.grid(random.below(50) == 0 ? 100 : 1 << 20) else {
            print("\(index) refused")
            continue
        }
        print("\(index) \(grid.columns) \(grid.rows) \(grid.maxRadius.bitPattern) \(grid.shapeCellBudget)")
        var blocked: [LoomNavShape] = [], open: [LoomNavShape] = []
        let size: Float = random.below(6) == 0 ? 20 : 3, most = random.below(4) == 0 ? 60 : 14
        for _ in 0..<5 {
            switch random.below(5) {
            case 0: (blocked, open) = ([], [])
            case 1 where !blocked.isEmpty: blocked.remove(at: random.below(blocked.count))
            case 2 where !blocked.isEmpty: blocked.append(blocked[random.below(blocked.count)])
            default: break
            }
            for _ in 0..<random.below(most) {
                guard let shape = area.shape(&random, random.below(100) == 0 ? size * 5000 : size) else {
                    print("no shape")
                    continue
                }
                switch random.below(8) {
                case 0: open.append(shape)
                case 1 where !blocked.isEmpty: blocked[random.below(blocked.count)] = shape
                default: blocked.append(shape)
                }
            }
            let updated = grid.update(blocked: blocked, open: open)
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325
            for value in grid.clearance { hash = (hash ^ UInt64(value.bitPattern)) &* 0x100_0000_01B3 }
            print("update \(updated) \(grid.lastUpdatedCells) \(grid.version) \(grid.ignoredShapes) \(grid.blocked.count) \(grid.open.count) \(grid.work) \(hash)")
            let radii = [0, random.between(0, 0.6) * cell, random.between(0, 6) * cell, random.below(10) == 0 ? broken[random.below(8)] : 0.3 * cell]
            for _ in 0..<12 {
                let radius = radii[random.below(4)]
                var a = area.point(&random, cell), b = area.point(&random, random.below(4) == 0 ? cell : 0)
                if random.below(200) == 0 { a.x = broken[random.below(8)] }
                if random.below(200) == 0 { b.y = broken[random.below(8)] }
                if random.below(40) == 0 { b = a }
                switch random.below(6) {
                case 0: print("clearance \(grid.clearance(at: a).bitPattern) \(grid.work)", terminator: "")
                case 1:
                    let free = grid.nearestFree(a, radius: radius)
                    print("free\(free.map { text([$0]) } ?? " none") \(grid.work)", terminator: "")
                case 2, 3: print("reachable \(grid.reachable(from: a, to: b, radius: radius)) \(grid.work)", terminator: "")
                default:
                    let expanded = random.below(5) == 0 ? random.below(40) - 2 : 20_000, smoothing = random.below(5) == 0 ? random.below(30) - 2 : 50_000
                    let path = grid.path(from: a, to: b, radius: radius, maxExpanded: expanded, smoothingWork: smoothing)
                    print("path \(path.map { "\($0.reached)" + text($0.points) } ?? "none") \(grid.lastExpanded) \(grid.work)", terminator: "")
                }
                print()
            }
        }
    }
}

func report(_ name: String, _ count: Int, _ work: (Int) -> Void) {
    let times = (0..<count).map { index -> Double in
        let start = DispatchTime.now().uptimeNanoseconds
        work(index)
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
    }.sorted()
    print("\(name) \(times[count / 2]) \(times[count - 1])")
}

func scene(_ side: Float, _ count: Int, _ size: Float, _ random: inout Random) -> (LoomNavGrid, Area, [LoomNavShape]) {
    let area = Area(x: 0, z: 0, width: side, depth: side, cell: 1)
    var shapes: [LoomNavShape] = []
    while shapes.count < count { if let shape = area.shape(&random, size) { shapes.append(shape) } }
    let grid = area.grid(1 << 20)!
    grid.update(blocked: shapes, open: [])
    return (grid, area, shapes)
}

func measure(_ only: String, _ scale: Int) {
    func wants(_ name: String) -> Bool { only == "all" || only == name }
    if wants("build") {
        var random = Random(state: 1)
        let (_, area, shapes) = scene(1024, 6000, 5, &random)
        report("build", 20 * scale) { _ in area.grid(1 << 20)!.update(blocked: shapes, open: []) }
    }
    if wants("move") {
        var random = Random(state: 2)
        var (grid, area, shapes) = scene(512, 1500, 5, &random)
        report("move", 400 * scale) { _ in
            for index in 0..<12 { shapes[index * 100] = LoomNavShape(circleX: area.point(&random, 0).x, z: area.point(&random, 0).y, radius: 1)! }
            grid.update(blocked: shapes, open: [])
        }
    }
    for (name, side, count, runs) in [("paths", 256 as Float, 400, 400), ("far", 1024, 6000, 40)] where wants(name) {
        var random = Random(state: 3)
        let (grid, area, _) = scene(side, count, 5, &random)
        report(name, runs * scale) { _ in _ = grid.path(from: area.point(&random, 0), to: area.point(&random, 0), radius: 0.4, maxExpanded: 400_000) }
    }
    if wants("regions") {
        var random = Random(state: 4)
        let (grid, area, _) = scene(1024, 6000, 5, &random)
        report("regions", 10 * scale) { index in _ = grid.reachable(from: area.point(&random, 0), to: area.point(&random, 0), radius: 0.2 + Float(index) * 0.01) }
    }
    for (scenery, seed, count, size) in [("ask", 5, 1500, 5), ("crowd", 7, 400, 60)] as [(String, UInt64, Int, Float)] where wants(scenery) {
        var random = Random(state: seed)
        let (grid, area, _) = scene(512, count, size, &random)
        let points = (0..<4000).map { _ in area.point(&random, 0) }
        for (name, ask) in [("reachable", { _ = grid.reachable(from: $0, to: $1, radius: 0.4) }),
                            ("nearest", { point, _ in _ = grid.nearestFree(point, radius: 0.4) }),
                            ("clearance", { point, _ in _ = grid.clearance(at: point) })] as [(String, (SIMD2<Float>, SIMD2<Float>) -> Void)] {
            report("\(scenery)-\(name)", 100 * scale) { _ in for index in 0..<2000 { ask(points[index], points[index + 2000]) } }
        }
    }
    if wants("frame") {
        var random = Random(state: 6)
        var (grid, area, shapes) = scene(256, 500, 5, &random)
        report("frame", 100 * scale) { _ in
            for index in 0..<10 { shapes[index * 40] = LoomNavShape(circleX: area.point(&random, 0).x, z: area.point(&random, 0).y, radius: 1)! }
            grid.update(blocked: shapes, open: [])
            for _ in 0..<30 { _ = grid.path(from: area.point(&random, 0), to: area.point(&random, 0), radius: 0.4) }
            for _ in 0..<100 {
                _ = grid.reachable(from: area.point(&random, 0), to: area.point(&random, 0), radius: 0.4)
                _ = grid.nearestFree(area.point(&random, 0), radius: 0.4)
            }
        }
    }
}

if let count = Int(CommandLine.arguments[1]) { answers(count, UInt64(CommandLine.arguments[2])!) } else { measure(CommandLine.arguments[1], Int(CommandLine.arguments[2])!) }
