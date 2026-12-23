import XCTest
@testable import LoomUI

final class ColorFilterTests: XCTestCase {
    private func bytes(_ components: [Double]) -> [Int] { components.map { Int(($0 * 255).rounded()) } }

    func testOnlyFullSaturationWithoutATintIsTheIdentity() {
        let full: [Double] = [1, 3, .nan, .infinity, -.infinity]
        for saturation in full {
            XCTAssertTrue(LoomColorFilter(saturation: saturation).isIdentity, "\(saturation)")
        }
        XCTAssertFalse(LoomColorFilter(saturation: 0.99).isIdentity)
        XCTAssertFalse(LoomColorFilter(tint: 0xffffff).isIdentity)
        XCTAssertEqual(LoomColorFilter().matrix, [[1, 0, 0], [0, 1, 0], [0, 0, 1]])
    }

    func testValuesOutsideTheirRangeAreCut() {
        XCTAssertEqual(LoomColorFilter(saturation: -1), LoomColorFilter(saturation: 0))
        XCTAssertEqual(LoomColorFilter(tint: 0xff12_3456), LoomColorFilter(tint: 0x12_3456))
        XCTAssertEqual(bytes(LoomColorFilter(saturation: 0.5).apply([2, -1, 0, 1])), [255, 0, 1, 255])
    }

    func testSaturationMovesTowardsTheLumaAndKeepsTheAlpha() {
        let gray = LoomColorFilter(saturation: 0), half = LoomColorFilter(saturation: 0.5)
        XCTAssertEqual(bytes(gray.apply([1, 0, 0, 1])), [76, 76, 76, 255])
        XCTAssertEqual(bytes(gray.apply([0, 1, 0, 0.5])), [150, 150, 150, 128])
        XCTAssertEqual(bytes(gray.apply([0, 0, 1, 0])), [29, 29, 29, 0])
        XCTAssertEqual(bytes(half.apply([1, 0, 0, 1])), [166, 38, 38, 255])
    }

    func testTheTintScalesEachChannelAfterTheSaturation() {
        XCTAssertEqual(bytes(LoomColorFilter(tint: 0x8040ff).apply([1, 1, 0.2, 0.25])), [128, 64, 51, 64])
        XCTAssertEqual(bytes(LoomColorFilter(saturation: 0, tint: 0x00ff00).apply([1, 1, 1, 1])), [0, 255, 0, 255])
        XCTAssertEqual(bytes(LoomColorFilter(saturation: 0, tint: 0xff8000).apply([1, 0, 0, 1])), [76, 38, 0, 255])
    }
}
