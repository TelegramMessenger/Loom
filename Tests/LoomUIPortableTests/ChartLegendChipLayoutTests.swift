import XCTest
@testable import LoomUI

final class ChartLegendChipLayoutTests: XCTestCase {
    func testLabelFrameAndShakeConstants() {
        let rect = ChartLegendChipLayout.labelFrame(chipWidth: 81, chipHeight: 29, labelWidth: 40, labelHeight: 14)
        XCTAssertEqual(rect.origin.x, 20)
        XCTAssertEqual(rect.origin.y, 7)
        XCTAssertEqual(rect.width, 40)
        XCTAssertEqual(rect.height, 14)
        XCTAssertEqual(ChartLegendChipLayout.shakeValues, [0, -5, 5, -3.5, 3.5, -1.5, 0])
        XCTAssertEqual(ChartLegendChipLayout.shakeDuration, 0.28)
        XCTAssertEqual(ChartLegendChipLayout.shakeKey, "chartLegendShake")
    }
}
