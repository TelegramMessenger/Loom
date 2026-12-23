import XCTest
@testable import LoomUI

final class ChartLegendChipLayoutTests: XCTestCase {
    func testShouldRenderAndDisplayTitle() {
        XCTAssertFalse(ChartLegendChipLayout.shouldRender(seriesCount: 0, width: 200))
        XCTAssertFalse(ChartLegendChipLayout.shouldRender(seriesCount: 1, width: 200))
        XCTAssertFalse(ChartLegendChipLayout.shouldRender(seriesCount: 2, width: 1))
        XCTAssertTrue(ChartLegendChipLayout.shouldRender(seriesCount: 2, width: 120))
        XCTAssertEqual(ChartLegendChipLayout.displayTitle("Joined", active: true), "✓ Joined")
        XCTAssertEqual(ChartLegendChipLayout.displayTitle("Joined", active: false), "Joined")
    }

    func testGlassAndFlatChipStyles() {
        let glassActive = ChartLegendChipLayout.chipStyle(width: 80, height: 28, isGlass: true, active: true)
        XCTAssertEqual(glassActive.cornerRadius, 14)
        XCTAssertEqual(glassActive.borderWidth, 1)
        XCTAssertTrue(glassActive.showsSheen)
        XCTAssertEqual(glassActive.sheenFrame.origin.x, 1)
        XCTAssertEqual(glassActive.sheenFrame.origin.y, 1)
        XCTAssertEqual(glassActive.sheenFrame.width, 78)
        XCTAssertEqual(glassActive.sheenFrame.height, 26)
        XCTAssertEqual(glassActive.sheenCornerRadius, 13)

        let glassInactive = ChartLegendChipLayout.chipStyle(width: 80, height: 28, isGlass: true, active: false)
        XCTAssertFalse(glassInactive.showsSheen)
        XCTAssertEqual(glassInactive.borderWidth, 1)

        let flatActive = ChartLegendChipLayout.chipStyle(width: 1, height: 24, isGlass: false, active: true)
        XCTAssertEqual(flatActive.cornerRadius, 6)
        XCTAssertEqual(flatActive.borderWidth, 0)
        XCTAssertFalse(flatActive.showsSheen)
        XCTAssertEqual(flatActive.sheenFrame.width, 0)

        let flatInactive = ChartLegendChipLayout.chipStyle(width: 60, height: 24, isGlass: false, active: false)
        XCTAssertEqual(flatInactive.borderWidth, 1)
        XCTAssertEqual(ChartLegendChipLayout.glassActiveBorderAlpha(isDark: true), 0.22)
        XCTAssertEqual(ChartLegendChipLayout.glassActiveBorderAlpha(isDark: false), 0.38)
    }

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
