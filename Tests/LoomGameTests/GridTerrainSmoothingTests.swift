import XCTest
@testable import LoomGame

final class GridTerrainSmoothingTests: XCTestCase {
    func testShortcutDoesNotCrossExpensiveTerrain() {
        let finder = LoomGridPathfinder()
        let cells: [UInt8] = [0, 240, 0, 0, 0, 0]
        let start = SIMD2<Int32>(0, 0)
        let goal = SIMD2<Int32>(2, 0)
        var path: [SIMD2<Int32>] = []
        XCTAssertTrue(finder.findPath(width: 3, height: 2, blocked: cells, from: start, to: goal,
                                      diagonal: false, smooth: true, into: &path))
        XCTAssertEqual(path, [start, SIMD2(0, 1), SIMD2(2, 1), goal])
        XCTAssertTrue(LoomGridPathfinder.lineIsClear(width: 3, height: 2, blocked: cells, from: start, to: goal))
    }

    func testRequiredCrossingStillCompressesStraightRuns() {
        let finder = LoomGridPathfinder()
        let goal = SIMD2<Int32>(2, 0)
        var path: [SIMD2<Int32>] = []
        XCTAssertTrue(finder.findPath(width: 3, height: 1, blocked: [0, 240, 0], from: .zero, to: goal,
                                      smooth: true, into: &path))
        XCTAssertEqual(path, [.zero, goal])
    }

    func testOpenGroundStillAllowsShortcuts() {
        let finder = LoomGridPathfinder()
        let goal = SIMD2<Int32>(2, 1)
        var path: [SIMD2<Int32>] = []
        XCTAssertTrue(finder.findPath(width: 3, height: 2, blocked: Array(repeating: 0, count: 6),
                                      from: .zero, to: goal, diagonal: false, smooth: true, into: &path))
        XCTAssertEqual(path, [.zero, goal])
    }

    func testUniformWeightedTerrainStillAllowsShortcuts() {
        let finder = LoomGridPathfinder()
        let goal = SIMD2<Int32>(19, 7)
        for cost: UInt8 in [10, 254] {
            let cells = Array(repeating: cost, count: 400)
            for diagonal in [false, true] {
                var path: [SIMD2<Int32>] = []
                XCTAssertTrue(finder.findPath(width: 20, height: 20, blocked: cells, from: .zero, to: goal,
                                              diagonal: diagonal, smooth: true, into: &path))
                XCTAssertEqual(path, [.zero, goal])
            }
        }
    }
}
