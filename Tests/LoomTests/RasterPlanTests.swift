import LoomCore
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

    func testACutCoversEveryPixelItTouches() {
        let canvas = CGSize(width: 100, height: 50)
        XCTAssertEqual(LoomRasterPlan.cut(CGRect(x: 10, y: 20, width: 30, height: 5), from: canvas, scale: 2), .init(x: 20, y: 40, width: 60, height: 10))
        XCTAssertEqual(LoomRasterPlan.cut(CGRect(x: 10.3, y: 20.7, width: 1, height: 1), from: canvas, scale: 1), .init(x: 10, y: 20, width: 2, height: 2))
        XCTAssertEqual(LoomRasterPlan.cut(CGRect(x: 0.1 + 0.2, y: 0, width: 0.7, height: 1), from: canvas, scale: 10), .init(x: 3, y: 0, width: 7, height: 10))
    }

    func testEmptyCutsStayEmptyAtFractionalPixelEdges() {
        let canvas = CGSize(width: 8, height: 8)
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 0.25, y: 1, width: 0, height: 1), from: canvas, scale: 2))
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 1, y: 0.25, width: 1, height: 0), from: canvas, scale: 2))
        XCTAssertEqual(LoomRasterPlan.cut(CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.25), from: canvas, scale: 2), .init(x: 0, y: 0, width: 1, height: 1))
    }

    func testACutStaysInsideTheCanvas() {
        let canvas = CGSize(width: 100, height: 50)
        XCTAssertEqual(LoomRasterPlan.cut(CGRect(x: -20, y: 40, width: 500, height: 500), from: canvas, scale: 1), .init(x: 0, y: 40, width: 100, height: 10))
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 100, y: 0, width: 10, height: 10), from: canvas, scale: 1))
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 5, y: 5, width: 0, height: 10), from: canvas, scale: 1))
        XCTAssertNil(LoomRasterPlan.cut(.null, from: canvas, scale: 1))
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 0, y: 0, width: 1e12, height: 1), from: canvas, scale: 1))
        XCTAssertNil(LoomRasterPlan.cut(CGRect(x: 0, y: 0, width: 9, height: 9), from: canvas, scale: 0))
    }
}
