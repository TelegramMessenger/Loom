import CLoomBridge
import Dispatch
import LoomBridge
@testable import LoomGame
import XCTest

final class LoomPathBridgeTests: XCTestCase {
    private func grid(_ side: Float = 32) throws -> LoomNavGrid {
        try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: side, sizeZ: side, cell: 0.5))
    }

    private func frame(size: Float = 8, cell: Float = 1, maxCells: Int64 = 64) -> LoomNavFrame {
        LoomNavFrame(origin_x: 0, origin_z: 0, size_x: size, size_z: size, cell: cell, max_cells: maxCells, shape_cells: 1024, columns: 0, rows: 0, state: 0)
    }

    private func question(_ width: Int64, _ height: Int64, to: Int32) -> LoomGridQuestion {
        LoomGridQuestion(width: width, height: height, max_expanded: .max, from_x: 0, from_y: 0, to_x: to, to_y: to, diagonal: true, smooth: true)
    }

    private func find(_ id: UInt64, _ blocked: [UInt8], _ question: LoomGridQuestion, room: Int = 4) -> (answer: LoomGridPath, cells: [Int32]) {
        var cells = [Int32](repeating: 7, count: room)
        return (loom_grid_path_find(id, blocked, blocked.count, question, &cells, room), cells)
    }

    func testAGridWithBrokenNumbersOrTooManyCellsIsRefused() throws {
        for bad in [frame(size: .nan), frame(size: -1), frame(size: .infinity), frame(cell: 0), frame(cell: .nan), frame(maxCells: 63), frame(maxCells: 0), frame(maxCells: .min)] {
            XCTAssertThrowsError(try LoomBridgeObject(loom_nav_grid_new(bad))) { XCTAssertEqual($0 as? LoomBridgeError, .refused) }
        }
        let kept = try LoomBridgeObject(loom_nav_grid_new(frame()))
        let known = loom_nav_grid_frame(kept.id)
        XCTAssertEqual([known.columns, known.rows, known.shape_cells], [8, 8, 1024])
    }

    func testBrokenShapesChangeNothing() throws {
        let kept = try LoomBridgeObject(loom_nav_grid_new(frame()))
        let wall: [Float] = [1, 4, 4, 0.5, 4, 0]
        XCTAssertEqual(loom_nav_grid_update(kept.id, wall, wall.count, 1).version, 1)
        for (numbers, blocked) in [(wall + [1], 1), (wall, 2), (wall, Int.max), ([0, .nan, 4, 1, 1, 0], 1), ([0, 4, 4, -1, 1, 0], 1), ([1, 4, 4, .infinity, 1, 0], 1), ([1, 4, 4, 1, 1, .nan], 1)] {
            XCTAssertEqual(loom_nav_grid_update(kept.id, numbers, numbers.count, blocked).state, LOOM_BRIDGE_REFUSED)
        }
        XCTAssertEqual(try loom_nav_grid_shapes(kept.id, false).numbers().map(Float.init(bitPattern:)), wall)
        XCTAssertEqual(loom_nav_grid_reachable(kept.id, LoomNavSegment(from_x: 1, from_z: 4, to_x: 7, to_z: 4, radius: 0)).version, 1)
    }

    func testAnswersGoOnlyIntoAWholeBuffer() throws {
        let kept = try LoomBridgeObject(loom_nav_grid_new(frame()))
        let path = loom_nav_grid_path(kept.id, LoomNavSegment(from_x: 1, from_z: 1, to_x: 7, to_z: 7, radius: 0), 100, 100)
        XCTAssertEqual(path.count, 2)
        XCTAssertEqual([path.x, path.z, path.to_x, path.to_z], [1, 1, 7, 7])
        for length in [0, 3, 5] {
            var points = [Float](repeating: 7, count: length)
            XCTAssertEqual(loom_nav_grid_points(kept.id, &points, length), LOOM_BRIDGE_REFUSED)
        }
        var points = [Float](repeating: 7, count: 4), clearances = [Float](repeating: 0, count: 63)
        XCTAssertEqual(loom_nav_grid_points(kept.id, &points, 4), LOOM_BRIDGE_DONE)
        XCTAssertEqual(points, [1, 1, 7, 7])
        XCTAssertEqual(loom_nav_grid_clearances(kept.id, &clearances, 63), LOOM_BRIDGE_REFUSED)
    }

    func testCellsWithBrokenSizesAreRefused() throws {
        let finder = try LoomBridgeObject(loom_grid_path_new())
        let cells = [UInt8](repeating: 0, count: 16)
        for (width, height) in [(Int64(0), Int64(16)), (4, 5), (-4, -4), (.max, .max), (.min, 1), (1 << 32, 1 << 32), (16, 0)] {
            XCTAssertEqual(find(finder.id, cells, question(width, height, to: 3)).answer.state, LOOM_BRIDGE_REFUSED)
            XCTAssertFalse(loom_grid_path_line_is_clear(cells, cells.count, question(width, height, to: 3)))
        }
        for end in [Int32.min, -1, 4, .max] {
            XCTAssertEqual(find(finder.id, cells, question(4, 4, to: end)).answer.state, LOOM_BRIDGE_REFUSED)
            XCTAssertFalse(loom_grid_path_line_is_clear(cells, cells.count, question(4, 4, to: end)))
        }
        XCTAssertEqual(find(finder.id, cells, question(4, 4, to: 3)).answer.count, 2)
    }

    func testAPathComesWithTheAnswerWhenItFits() throws {
        let finder = try LoomBridgeObject(loom_grid_path_new())
        let cells = [UInt8](repeating: 0, count: 16)
        for (room, path) in [(4, [0, 0, 3, 3]), (6, [0, 0, 3, 3, 0, 0]), (3, [0, 0, 0]), (0, [])] as [(Int, [Int32])] {
            let found = find(finder.id, cells, question(4, 4, to: 3), room: room)
            XCTAssertEqual(found.answer.count, 2)
            XCTAssertEqual(found.answer.state, LOOM_BRIDGE_DONE)
            XCTAssertEqual(found.cells, path)
        }
        var kept = [Int32](repeating: 0, count: 4)
        XCTAssertEqual(loom_grid_path_cells(finder.id, &kept, 4), LOOM_BRIDGE_DONE)
        XCTAssertEqual(kept, [0, 0, 3, 3])
    }

    func testLongAndShortPathsOfOneFinderAreWhole() {
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        for length in [2, 32, 33, 500, 1, 34, 501, 3] {
            let row = [UInt8](repeating: 0, count: length)
            XCTAssertTrue(finder.findPath(width: length, height: 1, blocked: row, from: [0, 0], to: [Int32(length) - 1, 0], into: &path))
            XCTAssertEqual(path, (0..<Int32(length)).map { [$0, 0] })
        }
    }

    func testTheCallersPathKeepsItsMemory() {
        var cells = [UInt8](repeating: 0, count: 128 * 128)
        for y in stride(from: 2, to: 126, by: 4) {
            for x in 0..<127 { cells[y * 128 + (y % 8 == 2 ? x : x + 1)] = 255 }
        }
        let finder = LoomGridPathfinder()
        var path: [SIMD2<Int32>] = []
        XCTAssertTrue(finder.findPath(width: 128, height: 128, blocked: cells, from: [0, 0], to: [127, 127], smooth: true, into: &path))
        let count = path.count, capacity = path.capacity
        XCTAssertGreaterThan(count, 30)
        for _ in 0..<100 {
            XCTAssertTrue(finder.findPath(width: 128, height: 128, blocked: cells, from: [0, 0], to: [127, 127], smooth: true, into: &path))
            XCTAssertEqual(path.count, count)
            XCTAssertEqual(path.capacity, capacity)
        }
        XCTAssertTrue(finder.findPath(width: 16, height: 16, blocked: [UInt8](repeating: 0, count: 256), from: [0, 0], to: [15, 15], into: &path))
        XCTAssertEqual(path.capacity, capacity)
    }

    func testRoutesOfOneTwoAndManyPointsAreWhole() throws {
        let grid = try grid()
        XCTAssertEqual(grid.path(from: [2, 2], to: [2, 2], radius: 0.4), LoomNavPath(points: [[2, 2]], reached: true))
        XCTAssertEqual(grid.path(from: [2, 2], to: [40, 2], radius: 0.4), LoomNavPath(points: [[2, 2], [32, 2]], reached: false))
        let walls = (0..<7).compactMap { LoomNavShape(boxX: $0 % 2 == 0 ? 14 : 18, z: Float($0) * 4 + 4, width: 28, depth: 0.5) }
        grid.update(blocked: walls, open: [])
        for _ in 0..<2 {
            let far = try XCTUnwrap(grid.path(from: [2, 2], to: [2, 30], radius: 0.4))
            XCTAssertGreaterThan(far.points.count, 14)
            XCTAssertEqual([far.points.first, far.points.last], [[2, 2], [2, 30]])
            XCTAssertEqual(Set(far.points).count, far.points.count)
            XCTAssertEqual(grid.path(from: [2, 2], to: [5, 2.5], radius: 0.4)?.points, [[2, 2], [5, 2.5]])
        }
    }

    func testAFreedObjectOrOneOfAnotherKindFails() throws {
        var freed: UInt64 = 0
        do {
            let kept = try LoomBridgeObject(loom_nav_grid_new(frame()))
            freed = kept.id
            XCTAssertEqual(loom_nav_grid_frame(freed).state, LOOM_BRIDGE_DONE)
        }
        let finder = try LoomBridgeObject(loom_grid_path_new())
        let ahead = LoomNavSegment(from_x: 0, from_z: 0, to_x: 1, to_z: 1, radius: 0)
        for id in [freed, finder.id, 0, .max] {
            XCTAssertEqual(loom_nav_grid_frame(id).state, LOOM_BRIDGE_FAILED)
            XCTAssertEqual(loom_nav_grid_path(id, ahead, 1, 1).state, LOOM_BRIDGE_FAILED)
            XCTAssertEqual(loom_nav_grid_reachable(id, ahead).state, LOOM_BRIDGE_FAILED)
            XCTAssertEqual(loom_nav_grid_update(id, [], 0, 0).state, LOOM_BRIDGE_FAILED)
        }
        XCTAssertEqual(find(freed, [0], question(1, 1, to: 0)).answer.state, LOOM_BRIDGE_FAILED)
    }

    func testAGridIsFreedWithItsSwiftObject() throws {
        weak var gone: LoomNavGrid?
        for _ in 0..<200 {
            let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 1000, sizeZ: 1000, cell: 1))
            XCTAssertEqual(grid.update(blocked: [], open: []), 1_000_000)
            gone = grid
        }
        XCTAssertNil(gone)
        let last = loom_grid_path_new()
        XCTAssertTrue(loom_bridge_free(last.id))
        for id in last.id - 200 ..< last.id { XCTAssertEqual(loom_nav_grid_frame(id).state, LOOM_BRIDGE_FAILED) }
    }

    func testGridsOfManyThreadsStayApart() throws {
        let grids = try (0..<8).map { _ in try grid() }
        let expected = try (0..<8).map { index in try route(grid(), index) }
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            for _ in 0..<20 { XCTAssertEqual(try? route(grids[index], index), expected[index]) }
        }
    }

    func testOneGridAskedByManyThreadsAnswersEachOfThem() throws {
        let shared = try LoomBridgeObject(loom_nav_grid_new(frame(size: 32, maxCells: 1024)))
        let wall: [Float] = [1, 16, 12, 0.5, 12, 0]
        _ = loom_nav_grid_update(shared.id, wall, wall.count, 1)
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            let z = Float(index % 20) + 1
            XCTAssertTrue(loom_nav_grid_reachable(shared.id, LoomNavSegment(from_x: 2, from_z: z, to_x: 30, to_z: z, radius: 0.5)).is_true)
            XCTAssertTrue(loom_nav_grid_nearest_free(shared.id, 16, 12, 0.5).is_true)
            XCTAssertGreaterThan(loom_nav_grid_path(shared.id, LoomNavSegment(from_x: 2, from_z: z, to_x: 30, to_z: z, radius: 0.5), 20_000, 50_000).count, 2)
        }
    }

    private func route(_ grid: LoomNavGrid, _ index: Int) throws -> LoomNavPath {
        let wall = try XCTUnwrap(LoomNavShape(boxX: 16, z: Float(index) + 4, width: 1, depth: 30))
        grid.update(blocked: [wall], open: [])
        return try XCTUnwrap(grid.path(from: [2, 4], to: [30, 4], radius: 0.4))
    }
}
