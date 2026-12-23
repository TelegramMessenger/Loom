import XCTest
@testable import LoomGame

final class NavGridSweepTests: XCTestCase {
    private typealias Point = SIMD2<Float>

    private func grid() -> LoomNavGrid {
        LoomNavGrid(originX: -16, originZ: -8, sizeX: 32, sizeZ: 16, cell: 1)!
    }

    private func clear(_ grid: LoomNavGrid, _ a: Point, _ b: Point, _ radius: Float) -> Bool {
        grid.segmentClear(a, b, radius, grid.clearance(at: a), grid.clearance(at: b))
    }

    func testOffCenterFenceSeparatesComponentsAndBlocksEndpointConnections() throws {
        let grid = grid()
        for angle: Float in [0, 17, 143] {
            let fence = LoomNavShape(boxX: 0.03125, z: 0, width: 0.0001, depth: 32, degrees: angle)!
            grid.update(blocked: [fence], open: [])
            for radius: Float in [0, 0.0005] {
                for sign: Float in [-1, 1] {
                    let a = Point(-12 * sign, 0), b = Point(12 * sign, 0)
                    XCTAssertFalse(grid.reachable(from: a, to: b, radius: radius))
                    let path = try XCTUnwrap(grid.path(from: a, to: b, radius: radius))
                    XCTAssertFalse(path.reached)
                    XCTAssertTrue(path.points.allSatisfy { (($0.x - fence.x) * fence.cosine - $0.y * fence.sine) * sign * fence.cosine < 0 })
                }
            }
        }
        grid.update(blocked: [LoomNavShape(boxX: 0.03125, z: 0, width: 0.001, depth: 16)!], open: [])
        XCTAssertFalse(grid.reachable(from: [-0.5, 0.5], to: [0.0625, 0.5], radius: 0))
    }

    func testSmoothingCannotSkipASubcellPostAcrossBuckets() throws {
        let grid = grid()
        let post = LoomNavShape(circleX: 0.03125, z: 0.5, radius: 0.001)!
        grid.update(blocked: [post], open: [])
        let a = Point(-14.5, 0.5), b = Point(14.5, 0.5)
        XCTAssertFalse(clear(grid, a, b, 0))
        for budget in [0, 1, 50_000] {
            let path = try XCTUnwrap(grid.path(from: a, to: b, radius: 0, smoothingWork: budget))
            XCTAssertTrue(path.reached)
            XCTAssertGreaterThan(path.points.count, 2)
            for (p, q) in zip(path.points, path.points.dropFirst()) {
                let v = q - p, w = Point(post.x, post.z) - p
                let t = min(1, max(0, (v * w).sum() / (v * v).sum()))
                let gap = w - v * t
                XCTAssertGreaterThanOrEqual((gap * gap).sum(), post.halfWidth * post.halfWidth)
            }
        }
    }

    func testOpenIntervalsMustCoverEveryBlockedSpanAfterRadiusInset() {
        let grid = grid()
        let wall = LoomNavShape(boxX: 0, z: 0, width: 4, depth: 16)!
        let left = LoomNavShape(boxX: -1.5, z: 0, width: 4, depth: 1)!
        let right = LoomNavShape(circleX: 1.5, z: 0, radius: 2)!
        let a = Point(-12, 0), b = Point(12, 0)
        grid.update(blocked: [wall], open: [right, left])
        XCTAssertTrue(clear(grid, a, b, 0.5))
        XCTAssertFalse(clear(grid, a, b, 0.5001))
        let shifted = LoomNavShape(circleX: 1.5001, z: 0, radius: 2)!
        grid.update(blocked: [wall], open: [left, shifted])
        XCTAssertFalse(clear(grid, a, b, 0.5))
        XCTAssertFalse(clear(grid, b, a, 0.5))
        XCTAssertTrue(clear(grid, a, b, 0.49))
    }

    func testSeparateBlockersAllowGapsOnlyInFreeSpace() {
        let grid = grid()
        let left = LoomNavShape(circleX: -9, z: 0, radius: 1)!
        let right = LoomNavShape(boxX: 9, z: 0, width: 2, depth: 2)!
        let a = Point(-15, 0), b = Point(15, 0)
        let bridge = LoomNavShape(boxX: -9, z: 0, width: 3, depth: 1)!
        let crossing = LoomNavShape(circleX: 9, z: 0, radius: 1.5)!
        grid.update(blocked: [right, left], open: [crossing, bridge])
        XCTAssertTrue(clear(grid, a, b, 0.25))
        XCTAssertFalse(clear(grid, a, b, 0.2501))
        grid.update(blocked: [left, right], open: [bridge])
        XCTAssertFalse(clear(grid, a, b, 0.25))
    }

    func testFreeStartInsideASubcellEnclosureCannotSnapThroughAWall() {
        let grid = grid()
        let ring = [LoomNavShape(boxX: 0, z: 0, width: 0.6, depth: 0.6)!]
        let inside = [LoomNavShape(circleX: 0, z: 0, radius: 0.2)!]
        grid.update(blocked: ring, open: inside)
        XCTAssertNil(grid.path(from: .zero, to: [3, 0], radius: 0.1))
        XCTAssertFalse(grid.reachable(from: .zero, to: [3, 0], radius: 0.1))
        grid.update(blocked: ring, open: [])
        XCTAssertEqual(grid.path(from: .zero, to: [3, 0], radius: 0.1)?.reached, true)
        XCTAssertTrue(grid.reachable(from: .zero, to: [3, 0], radius: 0.1))
    }

    func testTangencyAndRoundedCorners() {
        let grid = grid()
        grid.update(blocked: [LoomNavShape(boxX: 0, z: 0, width: 2, depth: 2)!], open: [])
        XCTAssertTrue(clear(grid, [-4, 1], [4, 1], 0))
        XCTAssertTrue(clear(grid, [-4, 1.5], [4, 1.5], 0.5))
        XCTAssertTrue(clear(grid, [1, 1.75], [1.75, 1], 0.5))
        XCTAssertFalse(clear(grid, [1, 1.70], [1.70, 1], 0.5))
        grid.update(blocked: [LoomNavShape(circleX: 0.03125, z: 0, radius: 0.25)!], open: [])
        XCTAssertTrue(clear(grid, [-4, 0.5], [4, 0.5], 0.25))
        XCTAssertFalse(clear(grid, [-4, 0.5], [4, 0.5], Float(0.25).nextUp))
    }

    func testGrazingSweepsAgainstConvexDistanceMinimum() {
        let grid = grid()
        let shapes = [LoomNavShape(circleX: 0.043, z: -0.07, radius: 0.32)!,
                      LoomNavShape(boxX: 0.13, z: 0.06, width: 1.25, depth: 0.35, degrees: 33)!]
        for shape in shapes {
            grid.update(blocked: [shape], open: [])
            for i in 0..<72 {
                let angle = Double(i) * .pi / 72
                let v = Point(Float(cos(angle)), Float(sin(angle)))
                let offset = Point(-v.y, v.x) * 1.25
                let a = offset - v * 6.7, b = offset + v * 5.3
                func distance(_ t: Double) -> Double {
                    let x = Double(a.x) + (Double(b.x) - Double(a.x)) * t - Double(shape.x)
                    let z = Double(a.y) + (Double(b.y) - Double(a.y)) * t - Double(shape.z)
                    if shape.kind == .circle { return hypot(x, z) - Double(shape.halfWidth) }
                    let radians = Double(shape.degrees) * .pi / 180
                    let dx = abs(x * cos(radians) - z * sin(radians)) - Double(shape.halfWidth)
                    let dz = abs(x * sin(radians) + z * cos(radians)) - Double(shape.halfDepth)
                    return hypot(max(0, dx), max(0, dz))
                }
                var low = 0.0, high = 1.0
                for _ in 0..<80 {
                    let u = (2 * low + high) / 3, v = (low + 2 * high) / 3
                    if distance(u) < distance(v) { high = v } else { low = u }
                }
                let minimum = Float(distance(low))
                for (p, q) in [(a, b), (b, a)] {
                    XCTAssertTrue(clear(grid, p, q, minimum - 0.00001))
                    XCTAssertFalse(clear(grid, p, q, minimum + 0.00001))
                }
            }
        }
    }

    func testFloodFillAndSearchVisitTheSameCellConnections() throws {
        var state: UInt64 = 29
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        var work = 0, expanded = 0, points = 0, connected = 0
        for (columns, rows) in [(1, 40), (40, 2), (3, 17), (16, 16), (32, 24)] {
            func makeGrid() -> LoomNavGrid { LoomNavGrid(originX: 0, originZ: 0, sizeX: Float(columns), sizeZ: Float(rows), cell: 1)! }
            for _ in 0..<3 {
                func shape(_ index: Int) -> LoomNavShape {
                    let x = Float(next(columns * 16)) / 16, z = Float(next(rows * 16)) / 16
                    if index % 3 == 0 { return LoomNavShape(circleX: x, z: z, radius: Float(1 + next(24)) / 16)! }
                    return LoomNavShape(boxX: x, z: z, width: Float(1 + next(96)) / 16, depth: Float(1 + next(32)) / 16, degrees: Float(next(4) * 90))!
                }
                let blocked = (0..<max(3, columns * rows / 16)).map(shape), open = (0..<3).map(shape)
                let grid = makeGrid(), reference = makeGrid()
                grid.update(blocked: blocked, open: open)
                reference.update(blocked: blocked, open: open)
                for radius: Float in [0, 0.25] {
                    let labels = componentLabels(reference, radius)
                    let free = labels.indices.filter { labels[$0] >= 0 }
                    guard !free.isEmpty else { continue }
                    for _ in 0..<12 {
                        let a = free[next(free.count)], b = free[next(free.count)]
                        let from = grid.center(a), to = grid.center(b)
                        let expected = labels[a] == labels[b] || clear(reference, from, to, radius)
                        XCTAssertEqual(grid.reachable(from: from, to: to, radius: radius), expected)
                        let path = try XCTUnwrap(grid.path(from: from, to: to, radius: radius))
                        XCTAssertEqual(path.reached, expected)
                        connected += expected ? 1 : 0
                        expanded += grid.lastExpanded
                        points += path.points.count
                    }
                }
                work += grid.work
            }
        }
        XCTAssertEqual([work, expanded, points, connected], [57957, 6678, 943, 264])
    }

    private func componentLabels(_ grid: LoomNavGrid, _ radius: Float) -> [Int] {
        var labels = [Int](repeating: -1, count: grid.cellCount)
        for seed in labels.indices where labels[seed] < 0 && grid.clearance[seed] >= radius {
            labels[seed] = seed
            var pending = [seed]
            while let cell = pending.popLast() {
                let x = cell % grid.columns, z = cell / grid.columns
                for nz in max(0, z - 1)...min(grid.rows - 1, z + 1) {
                    for nx in max(0, x - 1)...min(grid.columns - 1, x + 1) {
                        let near = nz * grid.columns + nx
                        guard labels[near] < 0,
                              grid.segmentClear(grid.center(cell), grid.center(near), radius, grid.clearance[cell], grid.clearance[near]) else { continue }
                        labels[near] = seed
                        pending.append(near)
                    }
                }
            }
        }
        return labels
    }
}
