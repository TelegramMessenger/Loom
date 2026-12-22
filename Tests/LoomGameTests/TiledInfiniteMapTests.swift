import Foundation
import LoomGame
import LoomTiledImport
import XCTest

final class TiledInfiniteMapTests: XCTestCase {
    private let gzip = "H4sIAAAAAAAC/2NgYGBgBGImBoYHzEAaAHZoWg8QAAAA"
    private let tileset = #"{"firstgid":1,"image":"t.png","imagewidth":64,"imageheight":64,"tilewidth":16,"tileheight":16,"columns":4,"tilecount":16,"tiles":[{"id":0,"properties":[{"name":"solid","type":"bool","value":true}]}]}"#

    private func parse(_ layers: String, map: String = #""infinite":true,"width":30,"height":20"#) throws -> LoomTilemap {
        try LoomTiled.parse(#"{\#(map),"tilewidth":16,"tileheight":16,"orientation":"orthogonal","tilesets":[\#(tileset)],"layers":[\#(layers)]}"#)
    }

    private func chunk(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ gids: [UInt32]) -> String {
        #"{"x":\#(x),"y":\#(y),"width":\#(width),"height":\#(height),"data":\#(gids)}"#
    }

    private func layer(_ chunks: String..., extra: String = "") -> String {
        #"{"type":"tilelayer","name":"ground","width":30,"height":20,"startx":-16,"starty":-16\#(extra),"chunks":[\#(chunks.joined(separator: ","))]}"#
    }

    private func assertRejects(_ text: @autoclosure () throws -> LoomTilemap, containing expected: String, line: UInt = #line) {
        XCTAssertThrowsError(try text(), line: line) { XCTAssertTrue("\($0)".contains(expected), "\($0)", line: line) }
    }

    func testChunksOnBothSidesOfTheOriginJoin() throws {
        let map = try parse(layer(chunk(-2, -1, 2, 2, [1, 2, 3, 4]), chunk(0, 0, 2, 2, [5, 6, 7, 8]), chunk(-2, 1, 2, 1, [9, 0])))
        XCTAssertEqual([map.width, map.height], [4, 3])
        XCTAssertEqual(map.layers.count, 1)
        XCTAssertEqual([map.layers[0].width, map.layers[0].height], [4, 3])
        XCTAssertEqual(map.layers[0].gids, [1, 2, 0, 0,
                                            3, 4, 5, 6,
                                            9, 0, 7, 8])
        XCTAssertTrue(map.layers[0].collides)
    }

    func testAllLayersShareOneOriginAndObjectsMoveWithTheTiles() throws {
        let map = try parse("""
        \(layer(chunk(4, 6, 1, 1, [1]))),
        {"type":"group","name":"fg","offsetx":2,"offsety":3,"layers":[\(layer(chunk(3, 5, 1, 1, [2 | LoomTilemap.flipVertical])))]},
        {"type":"objectgroup","name":"objects","offsetx":1,"offsety":0,"objects":[{"id":7,"name":"spawn","x":64,"y":96,"width":4,"height":4},{"id":8,"name":"coin","gid":2,"x":48,"y":96,"width":16,"height":16}]}
        """)
        XCTAssertEqual([map.width, map.height], [2, 2])
        XCTAssertEqual(map.layers.map(\.gids), [[0, 0, 0, 1], [2 | LoomTilemap.flipVertical, 0, 0, 0]])
        XCTAssertEqual(map.layers.map(\.name), ["ground", "fg/ground"])
        XCTAssertEqual(map.layers[1].offset, SIMD2(2, 3))
        XCTAssertEqual(map.objects.map { [$0.x, $0.y] }, [[17, 16], [1, 0]])
    }

    func testAnInfiniteMapMatchesTheSameFixedMap() throws {
        let infinite = try parse(layer(chunk(-16, 0, 2, 2, [1, 1, 0, 1]), chunk(-14, 0, 2, 2, [0, 2, 1, 1])))
        let fixed = try parse(#"{"type":"tilelayer","name":"ground","data":[1,1,0,2,0,1,1,1]}"#, map: #""width":4,"height":2"#)
        XCTAssertEqual(infinite, fixed)
    }

    func testEveryChunkUsesTheEncodingOfItsLayer() throws {
        let row: [UInt32] = [0, 1, 0xe000_0002, 3]
        var bytes = Data()
        for gid in row { for shift in [0, 8, 16, 24] { bytes.append(UInt8(truncatingIfNeeded: gid >> UInt32(shift))) } }
        for (data, compression) in [(bytes.base64EncodedString(), ""), (gzip, "gzip")] {
            let chunks = [0, 4].map { #"{"x":\#($0),"y":2,"width":4,"height":1,"data":"\#(data)"}"# }.joined(separator: ",")
            let map = try parse(layer(chunks, extra: #","encoding":"base64","compression":"\#(compression)""#))
            XCTAssertEqual([map.width, map.height], [8, 1], compression)
            XCTAssertEqual(map.layers[0].gids, row + row, compression)
        }
    }

    func testAMapWithoutChunksKeepsItsSize() throws {
        let map = try parse(layer() + #",{"type":"objectgroup","objects":[{"id":1,"x":8,"y":8}]}"#)
        XCTAssertEqual([map.width, map.height], [30, 20])
        XCTAssertEqual(map.layers[0].gids, [UInt32](repeating: 0, count: 600))
        XCTAssertEqual(map.objects.map(\.x), [8])
    }

    func testMalformedChunksAreRejected() {
        assertRejects(try parse(#"{"type":"tilelayer","name":"a","data":[1]}"#), containing: "tile layer a of an infinite map has no chunks")
        assertRejects(try parse(layer(chunk(0, 0, 1, 1, [1])), map: #""width":1,"height":1"#), containing: "has chunks, but the map is not infinite")
        assertRejects(try parse(layer("4")), containing: "chunk must be an object")
        assertRejects(try parse(layer(chunk(0, 0, 2, 2, [1, 2, 3]))), containing: "expected 4")
        assertRejects(try parse(layer(#"{"x":0,"y":0,"width":1,"height":1}"#)), containing: "no data")
        for key in ["x", "y", "width", "height"] {
            for value in ["null", "\"1\"", "1.5", "1e300", "true", "[]"] {
                let fields = ["x", "y", "width", "height"].map { "\"\($0)\":\($0 == key ? value : "1")" }.joined(separator: ",")
                assertRejects(try parse(layer("{\(fields),\"data\":[1]}")), containing: "\(key) ")
            }
        }
        for size in [0, -1, 4097] {
            assertRejects(try parse(layer(chunk(0, 0, size, 1, []))), containing: "width")
            assertRejects(try parse(layer(chunk(0, 0, 1, size, []))), containing: "height")
        }
    }

    func testSizeLimits() throws {
        XCTAssertEqual(try parse(layer(chunk(-2048, 0, 1, 1, [1]), chunk(2047, 0, 1, 1, [2]))).width, 4096)
        assertRejects(try parse(layer(chunk(-2048, 0, 1, 1, [1]), chunk(2048, 0, 1, 1, [2]))), containing: "spans 4097 × 1 tiles")
        assertRejects(try parse(layer(chunk(-1_048_576, 0, 1, 1, [1]), chunk(1_048_576, 0, 1, 1, [2]))), containing: "spans 2097153 × 1 tiles")
        assertRejects(try parse(layer(chunk(0, 0, 1, 1, [1]), chunk(4095, 4095, 1, 1, [2]))), containing: "cells")
        assertRejects(try parse(layer(chunk(1_048_577, 0, 1, 1, [1]))), containing: "x must be")
        let far = try parse(layer(chunk(1_048_576, -1_048_576, 1, 1, [1])))
        XCTAssertEqual(far.layers[0].gids, [1])
    }

    func testRepeatedChunksCannotMultiplyTheWork() {
        let gids = String(repeating: "0,", count: 65_535) + "0"
        let one = #"{"x":0,"y":0,"width":256,"height":256,"data":[\#(gids)]}"#
        assertRejects(try parse(layer(Array(repeating: one, count: 17).joined(separator: ","))), containing: "chunks have more than 1048576 cells")
    }

    func testDeepGroupsAreRejected() {
        let open = String(repeating: #"{"type":"group","layers":["#, count: 9), close = String(repeating: "]}", count: 9)
        assertRejects(try parse(open + layer(chunk(0, 0, 1, 1, [1])) + close), containing: "nest deeper than 8")
    }
}
