import XCTest
@testable import LoomUI

final class PortablePNGTests: XCTestCase {
    private func readBE32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    func testChecksumsMatchStandardVectors() {
        let sample = Array("123456789".utf8)
        XCTAssertEqual(LoomPortablePNG.crc32(sample), 0xcbf4_3926)
        XCTAssertEqual(LoomPortablePNG.adler32(Array("Wikipedia".utf8)), 0x11e6_0398)
    }

    func testEncodeRGBAProducesValidChunkStructureAndCRCs() throws {
        var pixels = [UInt8](repeating: 255, count: 2 * 2 * 4)
        LoomPortablePNG.fillRect(&pixels, width: 2, height: 2, x: 0, y: 0, w: 1, h: 1, hex: 0x112233)
        let png = try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: 2, height: 2, pixels: pixels))
        XCTAssertEqual(Array(png[0 ..< 8]), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])

        var offset = 8
        var chunks: [String] = []
        while offset < png.count {
            let length = Int(readBE32(png, at: offset))
            let typeStart = offset + 4
            let typeBytes = Array(png[typeStart ..< typeStart + 4])
            let name = try XCTUnwrap(String(bytes: typeBytes, encoding: .ascii))
            let expectedCRC = readBE32(png, at: typeStart + 4 + length)
            XCTAssertEqual(LoomPortablePNG.crc32(png, start: typeStart, count: 4 + length), expectedCRC, name)
            chunks.append(name)
            offset = typeStart + 4 + length + 4
        }
        XCTAssertEqual(offset, png.count)
        XCTAssertEqual(chunks, ["IHDR", "IDAT", "IEND"])
        XCTAssertEqual(readBE32(png, at: 16), 2)
        XCTAssertEqual(readBE32(png, at: 20), 2)
        XCTAssertEqual(Array(png[24 ..< 29]), [8, 6, 0, 0, 0])
    }

    func testEncodeRGBASupportsMultiBlockFaceTextureSize() throws {
        let w = 256
        let h = 128
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        LoomPortablePNG.fillRect(&pixels, width: w, height: h, x: 0, y: 0, w: w, h: h, hex: 0xdde4ee)
        LoomPortablePNG.fillRoundedRect(&pixels, width: w, height: h, x: 89.6, y: 38.4, w: 76.8, h: 43.52, radius: 14, hex: 0x1a2333)
        XCTAssertEqual(Array(pixels[0 ..< 4]), [0xdd, 0xe4, 0xee, 255])
        let center = (60 * w + 128) * 4
        XCTAssertEqual(Array(pixels[center ..< center + 4]), [0x1a, 0x23, 0x33, 255])

        let png = try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: w, height: h, pixels: pixels))
        let idatLen = Int(readBE32(png, at: 33))
        let rawBytes = (w * 4 + 1) * h
        XCTAssertGreaterThan(idatLen, 2 + rawBytes + 4)
        let idatType = 37
        XCTAssertEqual(LoomPortablePNG.crc32(png, start: idatType, count: 4 + idatLen), readBE32(png, at: idatType + 4 + idatLen))
    }

    func testEncodeRGBARejectsInvalidDimensionsAndBufferLength() {
        XCTAssertNil(LoomPortablePNG.encodeRGBA(width: 0, height: 1, pixels: []))
        XCTAssertNil(LoomPortablePNG.encodeRGBA(width: 1, height: 0, pixels: []))
        XCTAssertNil(LoomPortablePNG.encodeRGBA(width: 2, height: 2, pixels: [1, 2, 3, 4]))
        XCTAssertNil(LoomPortablePNG.encodeRGBA(width: Int.max, height: 1, pixels: []))
    }

    func testFillHelpersHandleOverflowAndNonFiniteInputs() {
        var pixels = [UInt8](repeating: 0, count: 2 * 2 * 4)
        LoomPortablePNG.fillRect(&pixels, width: Int.max, height: 2, x: 0, y: 0, w: 1, h: 1, hex: 0xff0000)
        XCTAssertEqual(pixels, [UInt8](repeating: 0, count: 16))

        LoomPortablePNG.fillRect(&pixels, width: 2, height: 2, x: Int.max - 1, y: 0, w: 10, h: 1, hex: 0xff0000)
        XCTAssertEqual(pixels, [UInt8](repeating: 0, count: 16))

        LoomPortablePNG.fillRect(&pixels, width: 2, height: 2, x: 1, y: 1, w: Int.max, h: Int.max, hex: 0x00ff00)
        XCTAssertEqual(Array(pixels[12 ..< 16]), [0, 255, 0, 255])

        let before = pixels
        LoomPortablePNG.fillRoundedRect(&pixels, width: 2, height: 2, x: .nan, y: 0, w: 2, h: 2, radius: 1, hex: 0x0000ff)
        LoomPortablePNG.fillRoundedRect(&pixels, width: 2, height: 2, x: 0, y: 0, w: .infinity, h: 2, radius: 1, hex: 0x0000ff)
        LoomPortablePNG.fillRoundedRect(&pixels, width: 2, height: 2, x: 1e30, y: 0, w: 2, h: 2, radius: 1, hex: 0x0000ff)
        XCTAssertEqual(pixels, before)
    }
}
