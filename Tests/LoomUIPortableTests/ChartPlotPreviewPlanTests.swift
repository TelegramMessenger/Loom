import XCTest
import LoomCore
import LoomGeometry
@testable import LoomUI

final class ChartPlotPreviewPlanTests: XCTestCase {
    func testOutlineStyleAndPreviewContextPlan() throws {
        let sharp = ChartPlotOutlineStyle(step: true)
        XCTAssertTrue(sharp.sharpCorners)
        XCTAssertEqual(sharp.lineWidth, ChartSeriesPaint.lineWidth)
        XCTAssertEqual(sharp.miterLimit, LoomChartPreviewSizePlan.miterLimit)

        let smooth = ChartPlotOutlineStyle(step: false)
        XCTAssertFalse(smooth.sharpCorners)

        XCTAssertNil(ChartPlotPreviewContextPlan(size: .zero, scale: 2, type: .line))
        let plan = try XCTUnwrap(ChartPlotPreviewContextPlan(size: CGSize(width: 120, height: 40), scale: 2, type: .step))
        XCTAssertEqual(plan.width, 240)
        XCTAssertEqual(plan.height, 80)
        XCTAssertEqual(plan.translateY, 80)
        XCTAssertEqual(plan.scaleX, 2)
        XCTAssertEqual(plan.scaleY, -2)
        XCTAssertEqual(plan.lineWidth, ChartSeriesPaint.previewLineWidth(.step))
        XCTAssertTrue(plan.sharpJoin)

        let linePlan = try XCTUnwrap(ChartPlotPreviewContextPlan(size: CGSize(width: 120, height: 40), scale: 2, type: .line))
        XCTAssertFalse(linePlan.sharpJoin)
    }
}
