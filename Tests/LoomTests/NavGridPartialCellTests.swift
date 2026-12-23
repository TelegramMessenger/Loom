import LoomGame
import XCTest

final class NavGridPartialCellTests: XCTestCase {
    func testWallAcrossAPartialLastColumnSeparatesTheGrid() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 10.2, sizeZ: 10, cell: 0.5))
        let wall = try XCTUnwrap(LoomNavShape(boxX: 5.1, z: 5, width: 10.24, depth: 1))
        grid.update(blocked: [wall], open: [])
        XCTAssertFalse(grid.reachable(from: [5, 1], to: [5, 9], radius: 0))
        let path = try XCTUnwrap(grid.path(from: [5, 1], to: [5, 9], radius: 0))
        XCTAssertFalse(path.reached)
        XCTAssertTrue(path.points.allSatisfy { $0.x <= 10.2 })
    }

    func testWallAcrossAPartialLastRowSeparatesTheGrid() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 10, sizeZ: 10.2, cell: 0.5))
        let wall = try XCTUnwrap(LoomNavShape(boxX: 5, z: 5.1, width: 1, depth: 10.24))
        grid.update(blocked: [wall], open: [])
        XCTAssertFalse(grid.reachable(from: [1, 5], to: [9, 5], radius: 0))
        let path = try XCTUnwrap(grid.path(from: [1, 5], to: [9, 5], radius: 0))
        XCTAssertFalse(path.reached)
        XCTAssertTrue(path.points.allSatisfy { $0.y <= 10.2 })
    }

    func testWallOfSingleTilesSeparatesASmallGrid() throws {
        let level = [
            "..........",
            "#######.##",
            "..........",
            "##.#######",
            "..........",
            "##########",
            "..........",
        ]
        var walls: [LoomNavShape] = []
        for (row, tiles) in level.enumerated() {
            for (column, tile) in tiles.enumerated() where tile == "#" {
                walls.append(try XCTUnwrap(LoomNavShape(boxX: Float(column) + 0.5, z: Float(row) + 0.5, width: 1, depth: 1)))
            }
        }
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 10, sizeZ: 7, cell: 1))
        grid.update(blocked: Array(walls.dropLast()), open: [])
        XCTAssertTrue(grid.reachable(from: [5, 0.5], to: [5, 6.5], radius: 0.3))
        grid.update(blocked: walls, open: [])
        XCTAssertEqual(grid.ignoredShapes, 0)
        XCTAssertFalse(grid.reachable(from: [5, 0.5], to: [5, 6.5], radius: 0.3))
        let path = try XCTUnwrap(grid.path(from: [5, 0.5], to: [5, 6.5], radius: 0.3))
        XCTAssertFalse(path.reached)
        XCTAssertTrue(path.points.allSatisfy { $0.y < 5 })
    }

    func testShapeBudgetFollowsTheCellLimitAndNotTheGridSize() throws {
        for (cellLimit, shapeLimit) in [(65_536, 512), (262_144, 4096)] {
            let posts = try (0..<shapeLimit).map { try XCTUnwrap(LoomNavShape(circleX: Float($0 % 64) * 0.25 + 2, z: Float($0 / 64) * 0.25 + 2, radius: 0.1)) }
            let small = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 20, sizeZ: 20, cell: 0.5, maxCells: cellLimit))
            small.update(blocked: posts, open: [])
            XCTAssertEqual(small.blocked.count, shapeLimit)
        }
        let ground = try XCTUnwrap(LoomNavShape(boxX: 128, z: 128, width: 256, depth: 256))
        let largest = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 256, sizeZ: 256, cell: 1, maxCells: 65_536))
        largest.update(blocked: Array(repeating: ground, count: 17), open: [])
        XCTAssertEqual(largest.blocked.count, 16)
    }

    func testNearestFreeStaysInsideAPartialLastColumn() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 10.2, sizeZ: 10, cell: 0.5))
        let block = try XCTUnwrap(LoomNavShape(boxX: 9.6, z: 5, width: 1, depth: 10))
        grid.update(blocked: [block], open: [])
        let free = try XCTUnwrap(grid.nearestFree([9.6, 5.25], radius: 0))
        XCTAssertEqual(free, [8.75, 5.25])
        XCTAssertTrue(grid.reachable(from: [1, 5], to: free, radius: 0))
    }

    func testCellsWithTheirCentreInsideTheGridStay() throws {
        for (size, cells) in [(Float(10), 20), (10.2, 20), (10.3, 21), (10.5, 21), (0.2, 1)] {
            let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: size, sizeZ: size, cell: 0.5))
            XCTAssertEqual(grid.cellCount, cells * cells, "\(size)")
        }
    }

    func testFallbacksStayInsideGridsNarrowerThanHalfACell() throws {
        let cases: [(size: SIMD2<Float>, center: SIMD2<Float>)] = [
            ([0.2, 0.2], [0.1, 0.1]),
            ([0.2, 1.5], [0.1, 0.25]),
            ([1.5, 0.2], [0.25, 0.1]),
        ]
        let point: SIMD2<Float> = [0.05, 0.05]
        let block = try XCTUnwrap(LoomNavShape(circleX: point.x, z: point.y, radius: 0.02))
        for (size, center) in cases {
            let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: size.x, sizeZ: size.y, cell: 0.5))
            grid.update(blocked: [block], open: [])
            XCTAssertEqual(grid.nearestFree(point, radius: 0), center)
            let path = try XCTUnwrap(grid.path(from: point, to: point, radius: 0))
            XCTAssertEqual(path.points, [point, center])
            XCTAssertFalse(path.reached)
        }
    }

    func testOpeningUpdatesCellsOnAnAxisNarrowerThanHalfACell() throws {
        let cases: [(size: SIMD2<Float>, center: SIMD2<Float>)] = [
            ([0.125, 1.5], [-0.9375, 2.75]),
            ([1.5, 0.125], [-0.25, 2.0625]),
        ]
        let start: SIMD2<Float> = [-1, 2]
        let block = try XCTUnwrap(LoomNavShape(boxX: -0.5, z: 2.5, width: 3, depth: 3))
        for (size, center) in cases {
            let grid = try XCTUnwrap(LoomNavGrid(originX: start.x, originZ: start.y, sizeX: size.x, sizeZ: size.y, cell: 0.5))
            let opening = try XCTUnwrap(LoomNavShape(circleX: center.x, z: center.y, radius: 0.02))
            grid.update(blocked: [block], open: [])
            XCTAssertNil(grid.nearestFree(start, radius: 0.01))
            XCTAssertEqual(grid.update(blocked: [block], open: [opening]), 1)
            XCTAssertEqual(grid.nearestFree(start, radius: 0.01), center)
            XCTAssertTrue(grid.reachable(from: start, to: center, radius: 0.01))
            XCTAssertEqual(grid.update(blocked: [block], open: []), 1)
            XCTAssertNil(grid.nearestFree(start, radius: 0.01))
        }
    }
}
