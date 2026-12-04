#if os(iOS)
import XCTest
import CoreGraphics
@testable import LoomUI

final class TouchRubberBandTests: XCTestCase {
    private func offset(_ value: Double, min: Double, max: Double, range: Double) -> Double {
        let geometry = ScrollRubberBandModel.Geometry(minimumOffset: min, maximumOffset: max, clipHeight: range)
        return ScrollRubberBandModel(geometry: geometry, hyperbolicCoefficient: ScrollRubberBandModel.touchHyperbolicCoefficient).touchOffset(value)
    }

    func testWithinBoundsReturnsOffsetUnchanged() {
        XCTAssertEqual(offset(50, min: 0, max: 100, range: 400), 50, accuracy: 1e-9)
    }

    func testPastMaxAppliesAsymptoticResistance() {
        XCTAssertEqual(offset(120, min: 0, max: 100, range: 400), 110.705596, accuracy: 1e-4)
    }

    func testPastMinIsSymmetric() {
        XCTAssertEqual(offset(-20, min: 0, max: 100, range: 400), -10.705596, accuracy: 1e-4)
    }

    func testZeroRangeReturnsOffsetUnchanged() {
        XCTAssertEqual(offset(120, min: 0, max: 100, range: 0), 120, accuracy: 1e-9)
    }
}
#endif
