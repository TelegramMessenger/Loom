import XCTest
@testable import LoomUI

final class BlurKernelTests: XCTestCase {
    func testUnderflowLeavesOnlyTheCenterTap() {
        for sigma: Float in [0, 0.01, 0.0101, 0.05, 0.06] {
            XCTAssertEqual(LoomBlurKernel.taps(sigma: sigma), [0, 1], "sigma = \(sigma)")
        }
    }

    func testSmallPositiveNeighborWeightKeepsItsTap() {
        let taps = LoomBlurKernel.taps(sigma: 0.08)
        XCTAssertEqual(taps.count, 4)
        XCTAssertEqual(taps.dropLast().last, 1)
        XCTAssertGreaterThan(taps.last ?? 0, 0)
        XCTAssertTrue(taps.allSatisfy(\.isFinite))
    }

    func testOrdinaryBlurKeepsThePairedOffsetsAndNormalizedWeights() {
        let taps = LoomBlurKernel.taps(sigma: 1)
        let expected: [Float] = [0, 0.39905028, 1.1824255, 0.29604182, 3, 0.004433048]
        XCTAssertEqual(taps.count, expected.count)
        for (actual, expected) in zip(taps, expected) {
            XCTAssertEqual(actual, expected, accuracy: 1e-6)
        }

        let wide = LoomBlurKernel.taps(sigma: 100)
        XCTAssertEqual(wide.count, 128)
        XCTAssertTrue(wide.allSatisfy(\.isFinite))
        let total = stride(from: 3, to: wide.count, by: 2).reduce(wide[1]) { $0 + 2 * wide[$1] }
        XCTAssertEqual(total, 1, accuracy: 1e-6)
    }
}
