import XCTest
@testable import Loom3D

final class AsciiBridge3DTests: XCTestCase {
    func testDrawReusesOnePassAcrossFineAndOrdinaryFramesWithDifferentFonts() {
        var random = AsciiRandom(state: 402)
        var frame = asciiFrame(&random, cols: 3, rows: 2, width: 18, height: 16)
        for i in frame.info.indices { frame.info[i].y = AsciiNodeStyle.standardDetail.rawValue }
        let atlas = AsciiMasks3D(slot: SIMD2(6, 10), config: frame.config) { _, w, h, _ in
            Array(repeating: 180, count: w * h)
        }
        let small = AsciiMasks3D(slot: SIMD2(3, 5), config: frame.config) { text, w, h, _ in
            text == "#" || text == " " ? Array(repeating: text == "#" ? 255 : 0, count: w * h) : nil
        }
        XCTAssertNotEqual(atlas.glyphs.ramp.count, small.glyphs.ramp.count)
        var pass = AsciiBridge3D()
        var cells = AsciiCells3D()
        var actual: [UInt8] = []
        for level in [2, 1, 2] {
            frame.fineLevel = level
            frame.fineRects = level == 1 ? [] : [SIMD4(0, 0, 2, 2)]
            let fine = level == 1 ? nil : small
            let coarse = cells.analyze(frame, glyphs: atlas.glyphs)
            let detail = cells.refine(frame, glyphs: small.glyphs, parent: coarse)
            XCTAssertEqual(detail.count, level == 1 ? 0 : 16)
            let image = AsciiImage3D(frame: frame, atlas: atlas, coarse: coarse, fine: fine, detail: detail)
            XCTAssertTrue(pass.draw(frame, width: 17, height: 19, atlas: atlas, fine: fine, pixels: &actual))
            XCTAssertEqual(actual, AsciiReferenceTests.picture(image, 17, 19))
            var broken = frame
            broken.info.removeLast()
            XCTAssertFalse(pass.draw(broken, width: 17, height: 19, atlas: atlas, fine: fine, pixels: &actual))
            XCTAssertTrue(actual.isEmpty)
        }
    }
}
