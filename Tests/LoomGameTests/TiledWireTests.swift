import Foundation
import LoomTiledImport
import XCTest

final class TiledWireTests: XCTestCase {
    private func map(_ bytes: Data) -> String {
        """
        {"width":1,"height":1,"tilewidth":16,"tileheight":16,"tilesets":[{"firstgid":1,"image":"tiles.png","imagewidth":16,"imageheight":16,"tilecount":1,"columns":1}],"layers":[{"type":"tilelayer","name":"ground","encoding":"base64","compression":"zlib","data":"\(bytes.base64EncodedString())"}]}
        """
    }

    func testClassFallbackForEmptyTileAndObjectTypes() throws {
        let source = """
        {"width":2,"height":1,"tilewidth":16,"tileheight":16,
         "tilesets":[{"firstgid":1,"image":"tiles.png","imagewidth":32,"imageheight":16,"tilecount":2,"columns":2,
           "tiles":[{"id":0,"type":"","class":"solid"},{"id":1,"type":"oneWay","class":"solid"}]}],
         "layers":[{"type":"tilelayer","data":[1,2]},
                   {"type":"objectgroup","objects":[{"id":1,"type":"","class":"spawn"},
                      {"id":2,"type":"exit","class":"spawn"},{"id":3,"class":"coin"},{"id":4}]}]}
        """
        let map = try LoomTiled.parse(source)
        let tiles = try XCTUnwrap(map.tilesets.first?.tiles)
        XCTAssertEqual(tiles[0]?.collision, .solid)
        XCTAssertEqual(tiles[1]?.collision, .oneWay)
        XCTAssertEqual(map.objects.map { $0.type }, ["spawn", "exit", "coin", ""])
    }

    func testNumericLayerRejectsBooleanTileIDs() throws {
        func parse(_ cell: String) throws -> [UInt32]? {
            try LoomTiled.parse("""
            {"width":1,"height":1,"tilewidth":16,"tileheight":16,"layers":[{"type":"tilelayer","data":[\(cell)]}]}
            """).layers.first?.gids
        }
        XCTAssertThrowsError(try parse("true"))
        XCTAssertThrowsError(try parse("false"))
        XCTAssertEqual(try parse("1"), [1])
        XCTAssertEqual(try parse("0"), [0])
    }

    func testNumericLayerPreservesGidBitsAndRejectsInvalidCells() throws {
        func parse(_ cells: String) throws -> [UInt32]? {
            let map = """
            {"width":4,"height":1,"tilewidth":16,"tileheight":16,"layers":[{"type":"tilelayer","data":\(cells)}]}
            """
            return try LoomTiled.parse(map).layers.first?.gids
        }
        XCTAssertEqual(try parse("[0,1.0,2147483648,4294967295]"), [0, 1, 0x8000_0000, UInt32.max])
        for invalid in ["-1", "1.5", "4294967296", "null", "\"1\""] {
            XCTAssertThrowsError(try parse("[0,1,2,\(invalid)]"))
        }
        XCTAssertThrowsError(try parse("[0,1,2]"))
        XCTAssertThrowsError(try parse("\"0123\""))
    }

    func testCompressedLayerRequiresExactStreamAndChecksum() throws {
        let bytes = Data([120, 156, 99, 100, 96, 96, 0, 0, 0, 8, 0, 2])
        XCTAssertEqual(try LoomTiled.parse(map(bytes)).layers.first?.gids, [1])
        XCTAssertThrowsError(try LoomTiled.parse(map(bytes + Data([0]))))
        for length in 0..<bytes.count {
            XCTAssertThrowsError(try LoomTiled.parse(map(bytes.prefix(length))))
        }
        var corrupt = bytes
        corrupt[corrupt.count - 1] ^= 1
        XCTAssertThrowsError(try LoomTiled.parse(map(corrupt)))
    }
}
