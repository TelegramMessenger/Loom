import Foundation

typealias Point = SIMD3<Float>

struct Random {
    var state: UInt64
    mutating func below(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % UInt64(limit))
    }
    mutating func between(_ low: Float, _ high: Float) -> Float { low + (high - low) * (Float(below(1_000_000)) / 1_000_000) }
    mutating func point(_ side: Float, _ height: Float) -> Point {
        let x = between(-2, side + 2), y = between(-height, height)
        return Point(x, y, between(-2, side + 2))
    }
}

func corner(_ x: Int, _ z: Int, _ heights: [Float], _ side: Int, _ cell: Float) -> Point {
    Point(Float(x) * cell, heights[z * (side + 1) + x], Float(z) * cell)
}

func tiles(_ side: Int, _ random: inout Random, missing: Int, step: Float) -> [[Point]] {
    var polygons: [[Point]] = []
    for z in 0..<side {
        for x in 0..<side where random.below(100) >= missing {
            let y = random.between(0, step), x = Float(x), z = Float(z)
            polygons.append([Point(x, y, z), Point(x, y, z + 1), Point(x + 1, y, z + 1), Point(x + 1, y, z)])
        }
    }
    return polygons
}

func terrain(_ side: Int, _ random: inout Random, missing: Int, height: Float, cell: Float) -> [[Point]] {
    let heights = (0..<(side + 1) * (side + 1)).map { _ in random.between(0, height) }
    var polygons: [[Point]] = []
    for z in 0..<side {
        for x in 0..<side {
            let a = corner(x, z, heights, side, cell), b = corner(x, z + 1, heights, side, cell)
            let c = corner(x + 1, z + 1, heights, side, cell), d = corner(x + 1, z, heights, side, cell)
            if random.below(100) >= missing { polygons.append([a, b, c]) }
            if random.below(100) >= missing { polygons.append([a, c, d]) }
        }
    }
    return polygons
}

func rounds(_ count: Int, _ random: inout Random, side: Float, size: Float, height: Float, most: Int) -> [[Point]] {
    (0..<count).map { _ in
        let middle = random.point(side, height), radius = random.between(size * 0.2, size), corners = 3 + random.below(most - 2)
        let turn = random.between(0, 6), slope = random.between(-0.3, 0.3)
        return (0..<corners).map { index in
            let angle = Double(turn) + Double(index) * 2 * .pi / Double(corners)
            let x = Float(cos(angle)) * radius
            return Point(middle.x + x, middle.y + x * slope, middle.z + Float(sin(angle)) * radius)
        }
    }
}

func halls(_ rows: Int, _ length: Int) -> [[Point]] {
    var polygons: [[Point]] = []
    func add(_ x: Float, _ z: Float, _ width: Float, _ depth: Float) {
        polygons.append([Point(x, 0, z), Point(x, 0, z + depth), Point(x + width, 0, z + depth), Point(x + width, 0, z)])
    }
    for row in 0..<rows {
        for x in 0..<length { add(Float(x), Float(row) * 2, 1, 1) }
        if row + 1 < rows { add(row % 2 == 0 ? Float(length - 1) : 0, Float(row) * 2 + 1, 1, 1) }
    }
    return polygons
}

func odd(_ random: inout Random) -> [[Point]] {
    let broken: [Float] = [.nan, .infinity, -.infinity, 1e7, 1.1e7, -1e7, 1e30, 0]
    return (0..<random.below(14)).map { _ in
        (0..<random.below(20)).map { _ in
            let x = random.below(30) == 0 ? broken[random.below(8)] : Float(random.below(12))
            let y = random.below(3) == 0 ? random.between(-1, 1) : 0
            return Point(x, y, random.below(60) == 0 ? broken[random.below(8)] : Float(random.below(12)))
        }
    }
}

func text(_ point: Point) -> String { " \(point.x.bitPattern),\(point.y.bitPattern),\(point.z.bitPattern)" }

struct Hash {
    var value: UInt64 = 0xCBF2_9CE4_8422_2325
    mutating func add(_ word: UInt32) { value = (value ^ UInt64(word)) &* 0x100_0000_01B3 }
    mutating func add(_ point: Point) { for axis in 0..<3 { add(point[axis].bitPattern) } }
}

func answers(_ count: Int, _ seed: UInt64) {
    var random = Random(state: seed)
    let values: [Float] = [.nan, .infinity, -.infinity, -1, 0, 0, 0.001, 0.01, 0.05, 0.05, 0.05, 0.2, 0.35, 0.35, 0.5, 1]
    var path: [Point] = []
    for index in 0..<count {
        let large = index % 200 == 0
        var side = Float(large ? 40 : 1 + random.below(9)), polygons: [[Point]]
        let missing = random.below(30), step = random.between(0, 0.8)
        switch index % 1000 == 7 ? 6 : random.below(6) {
        case 0: polygons = tiles(Int(side), &random, missing: missing, step: random.below(2) == 0 ? 0 : step)
        case 1: polygons = terrain(Int(side), &random, missing: missing, height: step, cell: 1)
        case 2: polygons = terrain(Int(side), &random, missing: missing, height: step, cell: 0.3)
        case 3: polygons = rounds(large ? 800 : random.below(60), &random, side: side, size: 2, height: 0.3, most: 16)
        case 4:
            polygons = tiles(Int(side), &random, missing: missing, step: 0) + rounds(6, &random, side: side, size: 1, height: 1, most: 8)
            for _ in 0..<random.below(5) {
                let a = Float(random.below(8)), b = Float(random.below(8)), wide = Float(1 + random.below(4)), y = random.between(0, 0.4)
                polygons.append([Point(a, y, b), Point(a, y, b + 1), Point(a + wide, y, b + 1), Point(a + wide, y, b)])
            }
        case 5: polygons = odd(&random); side = 12
        default:
            let one = rounds(1, &random, side: 4, size: 3, height: 1, most: 16)[0]
            polygons = Array(repeating: one, count: 1500) + tiles(4, &random, missing: 0, step: 0)
        }
        let shift = random.below(5) == 0 ? Point([1000, 100_000, 4_000_000][random.below(3)], 3, -777) : .zero
        for item in polygons.indices {
            if random.below(3) == 0 { polygons[item].reverse() }
            if shift != .zero { polygons[item] = polygons[item].map { $0 + shift } }
        }
        let climb = values[random.below(16)], weld = random.below(3) == 0 ? values[random.below(16)] : 0.01
        let mesh = LoomNavMesh(polygons: polygons, climb: climb, weld: weld)
        var hash = Hash()
        for polygon in 0..<mesh.polygonCount {
            hash.add(mesh.centroid(polygon))
            hash.add(mesh.height(of: polygon, x: shift.x + 1, z: shift.z + 2).bitPattern)
            for link in mesh.neighbours(of: polygon) {
                hash.add(UInt32(link))
                hash.add(mesh.linkLeft[link])
                hash.add(mesh.linkRight[link])
            }
        }
        print("\(index) \(polygons.count) \(mesh.polygonCount) \(mesh.portalCount) \(mesh.climb.bitPattern) \(mesh.weld.bitPattern) \(hash.value)")
        for _ in 0..<24 {
            var a = random.point(side, 1) + shift, b = random.point(side, 1) + shift
            if random.below(4) == 0 { a = Point(a.x.rounded(), 0, a.z.rounded()) }
            if random.below(100) == 0 { a[random.below(3)] = [Float.nan, .infinity, -1e30, 1e19][random.below(4)] }
            if random.below(50) == 0 { b *= 50 }
            let far = random.below(3) == 0 ? values[random.below(16)] : .infinity
            switch random.below(4) {
            case 0: print("at \(mesh.polygon(at: a, maxDistance: far) ?? -1)")
            case 1: print("nearest" + (mesh.nearest(a, maxDistance: far).map { " \($0.polygon)" + text($0.point) } ?? " none"))
            default:
                let found = mesh.findPath(from: a, to: b, into: &path)
                print("path \(found)" + path.map(text).joined())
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

func scenes(_ random: inout Random) -> [(name: String, side: Float, polygons: [[Point]])] {
    [("tiles", 64, tiles(64, &random, missing: 20, step: 0)),
     ("terrain", 67.5, terrain(45, &random, missing: 10, height: 1, cell: 1.5)),
     ("halls", 64, halls(32, 64)),
     ("rounds", 100, rounds(4096, &random, side: 100, size: 3, height: 0.2, most: 16))]
}

func measure(_ only: String, _ scale: Int) {
    var random = Random(state: 1)
    var path: [Point] = []
    for (scene, side, polygons) in scenes(&random) {
        func wants(_ name: String) -> Bool { only == "all" || only == name || only == "\(scene)-\(name)" }
        let build = wants("build"), paths = wants("paths"), nearest = wants("nearest"), far = wants("far"), at = wants("at")
        if build { report("\(scene)-build", 20 * scale) { _ in _ = LoomNavMesh(polygons: polygons) } }
        if !paths && !nearest && !far && !at { continue }
        let mesh = LoomNavMesh(polygons: polygons)
        let points = (0..<4000).map { _ in random.point(side, 1) }
        if paths { report("\(scene)-paths", 1000 * scale) { _ = mesh.findPath(from: points[$0 % 2000], to: points[$0 % 2000 + 2000], into: &path) } }
        if nearest { report("\(scene)-nearest", 100 * scale) { _ in for point in points { _ = mesh.nearest(point) } } }
        if far { report("\(scene)-far", 10 * scale) { _ in for index in 0..<100 { _ = mesh.nearest(points[index] * 3 + Point(0, 8, 0)) } } }
        if at { report("\(scene)-at", 100 * scale) { _ in for point in points { _ = mesh.polygon(at: point) } } }
    }
}

if let count = Int(CommandLine.arguments[1]) { answers(count, UInt64(CommandLine.arguments[2])!) } else { measure(CommandLine.arguments[1], Int(CommandLine.arguments[2])!) }
