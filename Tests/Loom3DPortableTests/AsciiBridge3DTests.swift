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

    func testAsciiRasterStagesOnlyOneBandPerLaneAndKeepsTheLastPartialBand() {
        let width = 512, height = 16 * RasterLane3D.bandHeight + 7
        let raster = SceneRaster3D()
        var view = SceneView3D()
        view.ascii = true
        view.background = 0xFF00_00FF
        XCTAssertTrue(raster.begin(view, width: width, height: height))
        raster.finish()
        XCTAssertLessThan(raster.bytes, width * height * 20)
        view.background = 0xFF00_FF00
        XCTAssertTrue(raster.begin(view, width: width, height: height))
        raster.finish(3..<17)
        for row in 0..<height {
            let i = (row + 1) * width - 1
            let color: [UInt8] = row < 3 * RasterLane3D.bandHeight ? [255, 0, 0, 255] : [0, 255, 0, 255]
            XCTAssertEqual(Array(raster.pixels[i * 4..<(i + 1) * 4]), color)
            XCTAssertEqual(raster.asciiInfo[i], AsciiBuffer3D.clear)
            XCTAssertEqual(raster.asciiDepth[i], 1)
        }
    }
}
