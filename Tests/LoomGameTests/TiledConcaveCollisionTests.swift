import LoomGame
import LoomTiledImport
import XCTest

final class TiledConcaveCollisionTests: XCTestCase {
    private typealias Point = SIMD2<Float>
    private let elbow = [(0, 0), (16, 0), (16, 4), (4, 4), (4, 16), (0, 16)]

    private func polygon(_ points: [(Int, Int)], transform: String = "") -> String {
        let values = points.map { "{\"x\":\($0.0),\"y\":\($0.1)}" }.joined(separator: ",")
        return "{\(transform)\"polygon\":[\(values)]}"
    }

    private func parse(_ objects: [String], gid: UInt32 = 1, width: Int = 16, height: Int = 16, preserve: Bool? = true) throws -> LoomTilemap {
        let properties = preserve.map { "[{\"name\":\"preserveConcavity\",\"type\":\"bool\",\"value\":\($0)}]" } ?? "[]"
        return try LoomTiled.parse("""
        {"width":1,"height":1,"tilewidth":\(width),"tileheight":\(height),
         "tilesets":[{"firstgid":1,"tilecount":1,"tiles":[{"id":0,"properties":\(properties),"objectgroup":{"objects":[\(objects.joined(separator: ","))]}}]}],
         "layers":[{"type":"tilelayer","data":[\(gid)]}]}
        """)
    }

    private func cross(_ a: Point, _ b: Point) -> Float { a.x * b.y - a.y * b.x }

    private func contains(_ polygons: [[Point]], _ point: Point) -> Bool {
        polygons.contains { p in
            p.indices.allSatisfy { cross(p[($0 + 1) % p.count] - p[$0], point - p[$0]) >= 0 }
        }
    }

    private func check(_ polygons: [[Point]], area: Float, file: StaticString = #filePath, line: UInt = #line) {
        var total: Float = 0
        for p in polygons {
            XCTAssertTrue((3...8).contains(p.count), file: file, line: line)
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count], c = p[(i + 2) % p.count]
                XCTAssertTrue((0...1).contains(a.x) && (0...1).contains(a.y), file: file, line: line)
                XCTAssertGreaterThan(cross(b - a, c - b), 0, file: file, line: line)
                total += cross(a, b) / 2
            }
        }
        XCTAssertEqual(total, area, accuracy: 0.00001, file: file, line: line)
    }

    func testDefaultAndDisabledKeepTheLegacyConvexHull() throws {
        let outline = polygon([(0, 0), (16, 0), (16, 8), (0, 8), (8, 4)], transform: "\"y\":8,")
        for setting in [nil, false] as [Bool?] {
            let map = try parse([outline], preserve: setting)
            XCTAssertEqual(map.colliders().polygons, [[Point(0, 0.5), Point(1, 0.5), Point(1, 1), Point(0, 1)]])
        }
        check(try parse([outline]).colliders().polygons, area: 0.375)
    }

    func testNotchSurvivesEitherWindingAndRedundantPoints() throws {
        let redundant = [(0, 0), (8, 0), (8, 0)] + Array(elbow.dropFirst()) + [(0, 0)]
        for points in [elbow, Array(elbow.reversed()), Array(redundant)] {
            let map = try parse([polygon(points)])
            XCTAssertEqual(map.tilesets.first?.tiles[0]?.collision, .custom)
            let parts = map.colliders().polygons
            check(parts, area: 7.0 / 16)
            XCTAssertFalse(contains(parts, Point(0.5, 0.5)))
            XCTAssertTrue(contains(parts, Point(0.125, 0.9)))
            XCTAssertTrue(contains(parts, Point(0.9, 0.125)))
        }
    }

    func testMultipleNotchesAtEveryStartingCorner() throws {
        let comb = [(0, 0), (16, 0), (16, 16), (12, 16), (12, 4), (10, 4), (10, 16), (6, 16), (6, 4), (4, 4), (4, 16), (0, 16)]
        for start in comb.indices {
            let outline = Array(comb[start...]) + Array(comb[..<start])
            let parts = try parse([polygon(outline)]).colliders().polygons
            check(parts, area: 13.0 / 16)
            XCTAssertFalse(contains(parts, Point(5.0 / 16, 0.75)))
            XCTAssertFalse(contains(parts, Point(11.0 / 16, 0.75)))
            XCTAssertTrue(contains(parts, Point(0.5, 0.75)))
        }
    }

    func testRotationBeforeScalingAndHorizontalFlip() throws {
        let object = polygon(elbow, transform: "\"x\":16,\"rotation\":90,")
        let parts = try parse([object], gid: 1 | LoomTilemap.flipHorizontal, height: 32).colliders().polygons
        check(parts, area: 7.0 / 32)
        XCTAssertFalse(contains(parts, Point(0.5, 0.25)))
        XCTAssertTrue(contains(parts, Point(0.9, 0.0625)))
        XCTAssertTrue(contains(parts, Point(0.1, 0.4)))
    }

    func testClippingCanDisconnectAContour() throws {
        let bridge = [(0, -8), (16, -8), (16, 16), (12, 16), (12, -4), (4, -4), (4, 16), (0, 16)]
        let parts = try parse([polygon(bridge)]).colliders().polygons
        check(parts, area: 0.5)
        for row in 0..<16 {
            for column in 0..<16 {
                let point = Point(Float(column) + 0.5, Float(row) + 0.5) / 16
                XCTAssertEqual(contains(parts, point), column < 4 || column >= 12)
            }
        }
    }

    func testEdgeCrossingsAreInterpolatedNotClamped() throws {
        let triangle = polygon([(-8, 0), (8, 0), (8, 16)])
        let outside = polygon([(-8, 0), (-4, -8), (0, 0)])
        for setting in [nil, false, true] as [Bool?] {
            let parts = try parse([triangle, outside], preserve: setting).colliders().polygons
            check(parts, area: 0.375)
            XCTAssertEqual(parts.count, 1)
            XCTAssertEqual(parts.first?.contains(Point(0, 0.5)), true)
        }
    }

    func testConvexOutlineBeyondVertexLimitRetainsArea() throws {
        let outline = [(4, 0), (12, 0), (15, 2), (16, 5), (16, 11), (15, 14), (12, 16), (4, 16), (1, 14), (0, 11), (0, 5), (1, 2)]
        let parts = try parse([polygon(outline)]).colliders().polygons
        XCTAssertEqual(parts.count, 2)
        check(parts, area: 230.0 / 256)
    }

    func testRejectsSelfIntersectionAndNonAdjacentTouch() {
        for points in [[(0, 0), (16, 16), (0, 16), (16, 0)], [(0, 0), (16, 0), (16, 16), (8, 0), (0, 16)]] {
            XCTAssertThrowsError(try parse([polygon(points)])) { error in
                XCTAssertTrue(String(describing: error).contains("intersects"))
            }
        }
    }

    func testCornerAndInputLimitsAreIndependent() throws {
        let manyCorners = (0..<51).map { ($0, $0 * $0) }
        let maximum = try parse([polygon(Array(manyCorners.prefix(50)))], width: 64, height: 4096).colliders().polygons
        XCTAssertEqual(maximum.count, 8)
        check(maximum, area: 19_600.0 / (64 * 4096))
        XCTAssertThrowsError(try parse([polygon(manyCorners)])) { error in
            XCTAssertTrue(String(describing: error).contains("50 corners"))
        }
        let redundant = Array(repeating: (0, 0), count: 250) + elbow
        check(try parse([polygon(redundant)]).colliders().polygons, area: 7.0 / 16)
        XCTAssertThrowsError(try parse([polygon(redundant + [(0, 0)])])) { error in
            XCTAssertTrue(String(describing: error).contains("256 points"))
        }
    }

    func testShapeBudgetCountsAllObjectsAfterDecomposition() throws {
        let square = "{\"width\":1,\"height\":1}"
        let eight = Array(repeating: square, count: 8)
        XCTAssertEqual(try parse(eight).colliders().polygons.count, 8)
        XCTAssertThrowsError(try parse(Array(eight.dropLast()) + [polygon(elbow)])) { error in
            XCTAssertTrue(String(describing: error).contains("8 convex shapes"))
        }
    }
}
