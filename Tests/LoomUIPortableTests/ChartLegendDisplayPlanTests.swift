import XCTest
import LoomCore
import LoomGeometry
@testable import LoomUI

final class ChartLegendDisplayPlanTests: XCTestCase {
    func testResolvedInkSeparatesWhiteSeriesFullAndSeriesAlpha() {
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .white(0.75)), .white(alpha: 0.75))
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .white(1)), .white(alpha: 1))
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .series(1)), .seriesFull)
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .series(0.4)), .seriesAlpha(0.4))
        XCTAssertEqual(ChartLegendPoolPlan.resolvedInk(for: .series(0)), .seriesAlpha(0))
    }
}
