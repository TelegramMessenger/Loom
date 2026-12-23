import XCTest
@testable import LoomUI

final class GlassPlacementCurveTests: XCTestCase {
    func testGeometryPathAndSpringDuration() {
        XCTAssertTrue(LoomGlassPlacementCurve.isGeometryPath("position"))
        XCTAssertTrue(LoomGlassPlacementCurve.isGeometryPath("position.x"))
        XCTAssertTrue(LoomGlassPlacementCurve.isGeometryPath("bounds"))
        XCTAssertTrue(LoomGlassPlacementCurve.isGeometryPath("bounds.size.width"))
        XCTAssertFalse(LoomGlassPlacementCurve.isGeometryPath("opacity"))
        XCTAssertFalse(LoomGlassPlacementCurve.isGeometryPath("transform.scale"))
        XCTAssertEqual(LoomGlassPlacementCurve.springDuration(mass: 1, stiffness: 100), 2 * .pi * 0.1, accuracy: 0.00001)
    }

    func testRemainingControlPointsSplitsLinearAndEaseCurves() {
        XCTAssertNil(LoomGlassPlacementCurve.remainingControlPoints(p1: CGPoint(x: 0.2, y: 0.2), p2: CGPoint(x: 0.8, y: 0.8), at: 0))
        XCTAssertNil(LoomGlassPlacementCurve.remainingControlPoints(p1: CGPoint(x: 0.5, y: 1.0), p2: CGPoint(x: 1.0, y: 1.0), at: 1.0))

        let linear = LoomGlassPlacementCurve.remainingControlPoints(p1: CGPoint(x: 0.25, y: 0.25), p2: CGPoint(x: 0.75, y: 0.75), at: 0.5)
        XCTAssertNotNil(linear)
        XCTAssertEqual(Double(linear?.c1.x ?? -1), Double(linear?.c1.y ?? -2), accuracy: 0.001)
        XCTAssertEqual(Double(linear?.c2.x ?? -1), Double(linear?.c2.y ?? -2), accuracy: 0.001)

        let ease = LoomGlassPlacementCurve.remainingControlPoints(p1: CGPoint(x: 0.42, y: 0.0), p2: CGPoint(x: 0.58, y: 1.0), at: 0.5)
        XCTAssertNotNil(ease)
        XCTAssertGreaterThan(Double(ease?.c1.x ?? -1), 0)
        XCTAssertLessThan(Double(ease?.c2.x ?? 2), 1)
    }
}
