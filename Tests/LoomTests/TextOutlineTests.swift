import LoomGeometry
import XCTest
@testable import LoomCore

final class TextOutlineTests: XCTestCase {
    func testGlyphPositionsAreCentredOnTheFullAdvanceAndFlippedAtTheBaseline() {
        let transform = LoomTextMeasure.outlineTransform(at: LoomPoint(x: 4.25, y: -1.5), advance: 17.5)
        XCTAssertEqual(LoomPoint.zero.applying(transform), LoomPoint(x: -4.5, y: 1.5))
        XCTAssertEqual(LoomPoint(x: 2, y: 7).applying(transform), LoomPoint(x: -2.5, y: -5.5))
    }

    func testOutlinePreservesTwoPixelsOfPaddingAndTheExtraPixelOfCoverage() {
        let bounds = LoomRect(x: -3, y: -9, width: 7, height: 10)
        XCTAssertEqual(LoomTextMeasure.outlineRect(bounds, scale: 1), LoomRect(x: -5, y: -11, width: 12, height: 15))
        XCTAssertEqual(LoomTextMeasure.outlineRect(bounds, scale: 2), LoomRect(x: -4, y: -10, width: 9.5, height: 12.5))
    }

    func testFractionalBoundsRoundTheOriginDownAndSizeUpInPixels() {
        let bounds = LoomRect(x: -2.125, y: 1.875, width: 4.125, height: 6.625)
        XCTAssertEqual(LoomTextMeasure.outlineRect(bounds, scale: 2), LoomRect(x: -3.5, y: 0.5, width: 7, height: 9.5))
    }
}
