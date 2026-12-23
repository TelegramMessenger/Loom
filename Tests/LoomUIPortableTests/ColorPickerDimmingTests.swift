import XCTest
@testable import LoomUI

final class ColorPickerDimmingTests: XCTestCase {
    func testFactorClampsAlphaAndMapsRange() {
        XCTAssertEqual(LoomColorPickerDimming.factor(-1), 255)
        XCTAssertEqual(LoomColorPickerDimming.factor(0), 255)
        XCTAssertEqual(LoomColorPickerDimming.factor(0.5), 127)
        XCTAssertEqual(LoomColorPickerDimming.factor(1), 0)
        XCTAssertEqual(LoomColorPickerDimming.factor(2), 0)
    }

    func testApplyScalesBGRAndPreservesAlphaAndPadding() {
        var pixels: [UInt8] = [
            255, 128, 0, 200, 0xaa, 0xbb,
            100, 50, 200, 255, 0xcc, 0xdd,
        ]
        LoomColorPickerDimming.apply(to: &pixels, width: 1, height: 2, bytesPerRow: 6, factor: 127)
        XCTAssertEqual(pixels, [
            127, 64, 0, 200, 0xaa, 0xbb,
            50, 25, 100, 255, 0xcc, 0xdd,
        ])
    }

    func testApplyIdentityAndZeroFactor() {
        let original: [UInt8] = [0, 17, 128, 255]
        var unchanged = original
        LoomColorPickerDimming.apply(to: &unchanged, width: 1, height: 1, bytesPerRow: 4, factor: 255)
        XCTAssertEqual(unchanged, original)

        var darkened = original
        LoomColorPickerDimming.apply(to: &darkened, width: 1, height: 1, bytesPerRow: 4, factor: 0)
        XCTAssertEqual(darkened, [0, 0, 0, 255])
    }
}
