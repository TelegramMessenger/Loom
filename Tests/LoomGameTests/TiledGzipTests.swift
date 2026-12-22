import Foundation
import LoomTiledImport
import XCTest

final class TiledGzipTests: XCTestCase {
    private let basic = Data(base64Encoded: "H4sIAAAAAAAC/2NgYGBgBGImBoYHzEAaAHZoWg8QAAAA")!
    private let extended = Data(base64Encoded: "H4sIHwAAAAAC/wQAVEVTVGF0bGFzAG5vdGUAWlZjYGBgYARiJgaGB8xAGgB2aFoPEAAAAA==")!

    private func cells(_ bytes: Data, width: Int = 4) throws -> [UInt32]? {
        try LoomTiled.parse("""
        {"width":\(width),"height":1,"tilewidth":8,"tileheight":8,"layers":[{"type":"tilelayer","encoding":"base64","compression":"gzip","data":"\(bytes.base64EncodedString())"}]}
        """).layers.first?.gids
    }

    func testPythonGzipAndOptionalFieldsPreserveFlipBits() throws {
        for bytes in [basic, extended] {
            XCTAssertEqual(try cells(bytes), [0, 1, 0xe0000002, 3])
        }
    }

    func testTruncationAndMemberBoundaries() {
        for length in 0..<extended.count {
            XCTAssertThrowsError(try cells(extended.prefix(length)), "length \(length)")
        }
        XCTAssertThrowsError(try cells(basic + basic, width: 8))
        XCTAssertThrowsError(try cells(basic + Data([0])))
        var extra = basic
        extra.insert(0, at: extra.count - 8)
        XCTAssertThrowsError(try cells(extra))
    }

    func testHeaderFieldsAndTrailerChecks() {
        for i in [0, 1, 2, 3, 10, 11, 12, 21, 26, 27, 28, 29] + Array((extended.count - 8)..<extended.count) {
            var bytes = extended
            bytes[i] ^= 0x80
            XCTAssertThrowsError(try cells(bytes), "offset \(i)")
        }
        for flag: UInt8 in [8, 16] {
            var missingTerminator = basic
            missingTerminator[3] = flag
            missingTerminator.replaceSubrange(10..<(basic.count - 8), with: [1, 2, 3])
            XCTAssertThrowsError(try cells(missingTerminator))
        }
    }

    func testForgedOutputSizesDoNotControlAllocation() {
        for width in [3, 5] {
            var bytes = basic
            bytes[bytes.count - 4] = UInt8(width * 4)
            XCTAssertThrowsError(try cells(bytes, width: width))
        }
        let oversized = Data(base64Encoded: "H4sIAAAAAAAC/+3BAQEAAACAkP6v7ggKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAauuOl9cQAAAA")!
        XCTAssertThrowsError(try cells(oversized))
    }
}
