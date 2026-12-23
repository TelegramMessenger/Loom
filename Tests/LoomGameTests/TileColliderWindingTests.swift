import LoomGame
import XCTest

final class TileColliderWindingTests: XCTestCase {
    func testFlippedSmallPolygonsKeepTheirWindingFarFromTheOrigin() throws {
        let shape = LoomTilePolygon([SIMD2(0, 0), SIMD2(0.03125, 0), SIMD2(0.03125, 0.03125)])
        let tileset = LoomTileset(image: "", tileWidth: 32, tileHeight: 32, columns: 1, tileCount: 1,
                                 tiles: [0: LoomTileInfo(collision: .custom, shapes: [shape])])
        let side = 512
        for flag in [UInt32(0), LoomTilemap.flipHorizontal, LoomTilemap.flipVertical, LoomTilemap.flipDiagonal,
                     LoomTilemap.flipHorizontal | LoomTilemap.flipVertical | LoomTilemap.flipDiagonal] {
            var gids = [UInt32](repeating: 0, count: side * side)
            gids[gids.count - 1] = 1 | flag
            let layer = LoomTileLayer(name: "ground", width: side, height: side, gids: gids)
            let map = LoomTilemap(width: side, height: side, tileWidth: 32, tileHeight: 32, tilesets: [tileset], layers: [layer])
            let region = LoomTileRect(x: side - 1, y: side - 1, width: 1, height: 1)
            let polygon = try XCTUnwrap(map.colliders(region: region).polygons.first)
            XCTAssertEqual(polygon.count, 3)
            let a = polygon[1] - polygon[0], b = polygon[2] - polygon[0]
            XCTAssertEqual(a.x * b.y - a.y * b.x, 0.03125 * 0.03125, accuracy: 0.000001, "flip \(flag)")
        }
    }
}
