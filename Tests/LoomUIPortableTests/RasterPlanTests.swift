import LoomCore
@testable import LoomUI
import XCTest

final class RasterPlanTests: XCTestCase {
    private struct Placement {
        var scale = CGPoint(x: 1, y: 1)
        var offset = CGPoint.zero

        init(_ plan: LoomRasterPlan) {
            var scale = CGPoint(x: 1, y: 1), offset = CGPoint.zero
            plan.place(scaleBy: { scale = CGPoint(x: scale.x * $0, y: scale.y * $1) }, translateBy: { offset = CGPoint(x: offset.x + scale.x * $0, y: offset.y + scale.y * $1) })
            self.scale = scale
            self.offset = offset
        }

        func callAsFunction(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale.x + offset.x, y: y * scale.y + offset.y) }
    }

    private let rect = CGRect(x: 10, y: 20, width: 30.5, height: 40)

    func testTheRectFillsTheBitmap() throws {
        let plan = try XCTUnwrap(LoomRasterPlan(rect, scale: 2, flipped: false))
        XCTAssertEqual([plan.width, plan.height], [61, 80])
        let place = Placement(plan)
        XCTAssertEqual(place(10, 20), .zero)
        XCTAssertEqual(place(40.5, 60), CGPoint(x: 61, y: 80))
    }

    func testAFlippedViewStandsUprightInTheBitmap() throws {
        let place = Placement(try XCTUnwrap(LoomRasterPlan(rect, scale: 2, flipped: true)))
        XCTAssertEqual(place(10, 60), .zero)
        XCTAssertEqual(place(10, 20), CGPoint(x: 0, y: 80))
        XCTAssertEqual(place(40.5, 60), CGPoint(x: 61, y: 0))
    }

    func testPartialPixelsRoundUpAndUnusableRequestsAreRefused() {
        XCTAssertEqual(LoomRasterPlan(CGRect(x: 0, y: 0, width: 10.1, height: 0.4), scale: 1, flipped: false).map { [$0.width, $0.height] }, [11, 1])
        XCTAssertNil(LoomRasterPlan(rect, scale: 0, flipped: false))
        XCTAssertNil(LoomRasterPlan(rect, scale: -1, flipped: false))
        XCTAssertNil(LoomRasterPlan(CGRect(x: 0, y: 0, width: 0, height: 10), scale: 1, flipped: false))
        XCTAssertNil(LoomRasterPlan(CGRect(x: 2e9, y: 0, width: 10, height: 10), scale: 1, flipped: false))
        XCTAssertNil(LoomRasterPlan(CGRect(x: 0, y: 0, width: CGFloat(LoomRuntimeLimits.bitmapSide + 1), height: 10), scale: 1, flipped: false))
        XCTAssertNil(LoomRasterPlan(CGRect(x: 0, y: 0, width: CGFloat.nan, height: 10), scale: 1, flipped: false))
    }
}
