import LoomGame
import LoomTiledImport
import XCTest

final class TiledCollisionRotationTests: XCTestCase {
    func testRotatedRectangleAndPolygonUsePixelCoordinates() throws {
        let map = try LoomTiled.parse("""
        {"width":1,"height":1,"tilewidth":32,"tileheight":16,
         "tilesets":[{"firstgid":1,"tilecount":1,"tiles":[{"id":0,"objectgroup":{"objects":[
           {"x":16,"y":4,"width":8,"height":4,"rotation":90},
           {"x":8,"y":12,"rotation":-90,"polygon":[{"x":0,"y":0},{"x":8,"y":0},{"x":0,"y":4}]}
         ]}}]}]}
        """)
        let shapes = try XCTUnwrap(map.tilesets.first?.tiles[0]?.shapes)
        XCTAssertEqual(shapes.count, 2)
        let rect = try XCTUnwrap(shapes.first).points
        XCTAssertEqual(rect.count, 4)
        XCTAssertEqual(rect.map(\.x).min(), 0.375)
        XCTAssertEqual(rect.map(\.y).max(), 0.75)
        let triangle = try XCTUnwrap(shapes.last).points
        XCTAssertEqual(triangle.count, 3)
        XCTAssertTrue(triangle.contains(SIMD2(0.25, 0.25)))
        XCTAssertTrue(triangle.contains(SIMD2(0.375, 0.75)))
    }
}
