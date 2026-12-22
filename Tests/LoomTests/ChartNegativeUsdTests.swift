import LoomCore
import XCTest

final class ChartNegativeUsdTests: XCTestCase {
    func testNegativeAmountsKeepTheDecimalsOfPositiveOnes() {
        XCTAssertEqual(ChartMath.formatUsd(-2_000_000_000, currency: "TON", rate: 5.2), "~$-10.4")
        XCTAssertEqual(ChartMath.formatUsd(-1_500, currency: "XTR", rate: 1), "~$-1500.0")
        XCTAssertEqual(ChartMath.formatUsd(-500_000_000, currency: "TON", rate: 1.5), "~$-0.750")
        XCTAssertEqual(ChartMath.formatUsd(-1, currency: "XTR", rate: 1), "~$-1.000")
    }

    func testNegativeAxisLabelsKeepTheDecimalsOfPositiveOnes() {
        let scale = ChartMath.verticalScale(range: -20...20, plotHeight: 300)
        let labels = ChartMath.verticalTicks(scale: scale, displayedRange: scale.range, currency: "XTR", rate: 1).map(\.label)
        XCTAssertEqual(labels, ["~$-20.0", "~$-10.0", "~$0.000", "~$10.0"])
    }
}
