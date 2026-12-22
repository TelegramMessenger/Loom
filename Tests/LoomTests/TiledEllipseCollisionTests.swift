import Foundation
import LoomTiledImport
import XCTest

final class TiledEllipseCollisionTests: XCTestCase {
    private func shapes(_ object: String, properties: String = "", tile: Int = 16) throws -> [[SIMD2<Float>]] {
        let map = try LoomTiled.parse("""
        {"width":1,"height":1,"tilewidth":\(tile),"tileheight":\(tile),"tilesets":[{"firstgid":1,"tilecount":1,"tiles":[
          {"id":0,\(properties)"objectgroup":{"objects":[\(object)]}}]}]}
        """)
        return try XCTUnwrap(map.tilesets.first?.tiles[0]?.shapes).map(\.points)
    }

    func testAnEllipseLeavesTheCornersOfItsBoxOpen() throws {
        let concave = #""properties":[{"name":"preserveConcavity","type":"bool","value":true}],"#
        for properties in ["", concave] {
            let shapes = try shapes(#"{"x":0,"y":4,"width":16,"height":8,"ellipse":true}"#, properties: properties)
            XCTAssertEqual(shapes.count, 1)
            let points = try XCTUnwrap(shapes.first)
            XCTAssertEqual(points.count, 8)
            for (value, expected) in [(points.map(\.x).min(), 0), (points.map(\.x).max(), 1), (points.map(\.y).min(), 0.25), (points.map(\.y).max(), 0.75)] as [(Float?, Float)] {
                XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 1e-5)
            }
            for point in points {
                XCTAssertEqual(hypot((point.x - 0.5) / 0.5, (point.y - 0.5) / 0.25), 1, accuracy: 1e-4)
            }
        }
    }

    func testAnEllipseAcrossTheTileEdgeKeepsOnlyItsPartInside() throws {
        let points = try XCTUnwrap(try shapes(#"{"x":-15,"y":0,"width":16,"height":16,"ellipse":true}"#).first)
        XCTAssertGreaterThanOrEqual(points.count, 3)
        for point in points {
            XCTAssertGreaterThanOrEqual(point.x, 0)
            XCTAssertLessThanOrEqual(hypot(point.x + 0.4375, point.y - 0.5), 0.5001)
        }
    }

    func testAnEllipseCutByTheTileKeepsItsWholeInside() throws {
        let object = #"{"x":-3,"y":0,"width":64,"height":64,"ellipse":true}"#
        let polygons = try shapes(object, tile: 64)
        XCTAssertEqual(polygons.count, 2)
        XCTAssertTrue(polygons.allSatisfy { $0.count <= 8 })
        let points = Set(polygons.flatMap { $0 })
        XCTAssertEqual(points.count, 9)
        XCTAssertEqual(points.filter { $0.x == 0 }.count, 2)
        let box = #"{"x":0,"y":0,"width":8,"height":8}"#
        XCTAssertEqual(try shapes(([object] + Array(repeating: box, count: 6)).joined(separator: ","), tile: 64).count, 8)
        XCTAssertThrowsError(try shapes(([object] + Array(repeating: box, count: 7)).joined(separator: ","), tile: 64))
    }

    func testASmallEllipseInALargeTileKeepsItsShape() throws {
        let points = try XCTUnwrap(try shapes(#"{"x":100,"y":100,"width":2,"height":2,"ellipse":true}"#, tile: 4096).first)
        XCTAssertEqual(points.count, 8)
    }

    func testARectangleKeepsItsCorners() throws {
        let points = try XCTUnwrap(try shapes(#"{"x":0,"y":0,"width":16,"height":16,"ellipse":false}"#).first)
        XCTAssertEqual(Set(points), [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
    }
}
