import XCTest
@testable import LoomGame

final class NavGridExactReachabilityTests: XCTestCase {
    func testOutsideDestinationsOnlyYieldPartialPaths() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 4, sizeZ: 4, cell: 1))
        let start = SIMD2<Float>(2, 2)
        let targets: [SIMD2<Float>] = [SIMD2(5, 2), SIMD2(-1, 2), SIMD2(2, 5), SIMD2(2, -1)]
        for target in targets {
            let path = try XCTUnwrap(grid.path(from: start, to: target, radius: 0))
            XCTAssertFalse(path.reached)
            XCTAssertEqual(path.points.last, grid.clamp(target))
            XCTAssertFalse(grid.reachable(from: start, to: target, radius: 0))
        }
    }

    func testExactBoundaryRemainsReachableFromProjectedStart() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 4, sizeZ: 4, cell: 1))
        let start = SIMD2<Float>(-1, 2)
        let target = SIMD2<Float>(4, 2)
        XCTAssertTrue(grid.reachable(from: start, to: target, radius: 0))
        let path = try XCTUnwrap(grid.path(from: start, to: target, radius: 0))
        XCTAssertTrue(path.reached)
        XCTAssertEqual(path.points.last, target)
    }
}
