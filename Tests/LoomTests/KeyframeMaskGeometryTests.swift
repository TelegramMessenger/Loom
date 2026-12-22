import Foundation
import LoomGeometry
import XCTest

final class KeyframeMaskGeometryTests: XCTestCase {
    private func assertPoint(_ actual: CGPoint?, _ expected: CGPoint, accuracy: CGFloat = 0.000_001, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("missing point", file: file, line: line) }
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
    }

    private func extent(_ points: [CGPoint]) -> CGRect {
        var rect = CGRect.null
        for point in points { rect = rect.union(CGRect(x: point.x, y: point.y, width: 0, height: 0)) }
        return rect
    }

    func testClipKeepsIntersectionsInsideEveryEdge() {
        let clipped = LoomKeyframeMaskGeometry.clip([
            CGPoint(x: -5, y: 5),
            CGPoint(x: 5, y: 5),
            CGPoint(x: 5, y: 15),
        ], to: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertGreaterThanOrEqual(clipped.count, 4)
        XCTAssertTrue(clipped.allSatisfy { (0 ... 10).contains($0.x) && (0 ... 10).contains($0.y) })
        let clippedExtent = extent(clipped)
        XCTAssertEqual(clippedExtent.minX, 0, accuracy: 0.000_001)
        XCTAssertEqual(clippedExtent.minY, 5, accuracy: 0.000_001)
        XCTAssertEqual(clippedExtent.maxX, 5, accuracy: 0.000_001)
        XCTAssertEqual(clippedExtent.maxY, 10, accuracy: 0.000_001)
    }

    func testClipEmptyAndFullyOutsidePolygons() {
        XCTAssertEqual(LoomKeyframeMaskGeometry.clip([], to: CGRect(x: 0, y: 0, width: 1, height: 1)), [])
        let outside = LoomKeyframeMaskGeometry.clip([
            CGPoint(x: -4, y: -4),
            CGPoint(x: -2, y: -4),
            CGPoint(x: -3, y: -2),
        ], to: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(outside, [])
    }

    func testIdentityPolygonUsesThePaddedBoundsAndRoundTrips() {
        let bounds = CGRect(x: 10, y: 20, width: 100, height: 60)
        let points = LoomKeyframeMaskGeometry.polygon(
            CGRect(x: -1000, y: -1000, width: 2000, height: 2000),
            bounds: bounds,
            anchor: CGPoint(x: 60, y: 50),
            transform: .identity
        )
        XCTAssertEqual(points.count, 4)
        let identityExtent = extent(points)
        XCTAssertEqual(identityExtent.minX, -90, accuracy: 0.000_001)
        XCTAssertEqual(identityExtent.minY, -80, accuracy: 0.000_001)
        XCTAssertEqual(identityExtent.maxX, 210, accuracy: 0.000_001)
        XCTAssertEqual(identityExtent.maxY, 180, accuracy: 0.000_001)
    }

    func testPerspectiveMaskBoundaryMatchesForwardProjection() {
        let transform = LoomTransform3D(
            m11: 1, m12: 0, m13: 0, m14: 0,
            m21: 0, m22: 0.7071, m23: 0.7071, m24: -0.0014,
            m31: 0, m32: -0.7071, m33: 0.7071, m34: 0,
            m41: 0, m42: 0, m43: 0, m44: 1
        )
        let anchor = CGPoint(x: 50, y: 30)
        let points = LoomKeyframeMaskGeometry.polygon(
            CGRect(x: -1000, y: 30, width: 2000, height: 1000),
            bounds: CGRect(x: 0, y: 0, width: 100, height: 60),
            anchor: anchor,
            transform: transform
        )
        XCTAssertFalse(points.isEmpty)
        let shown = points.map { point -> CGPoint in
            let x = point.x - anchor.x, y = point.y - anchor.y
            let w = x * transform.m14 + y * transform.m24 + transform.m44
            return CGPoint(x: anchor.x + (x * transform.m11 + y * transform.m21 + transform.m41) / w,
                           y: anchor.y + (x * transform.m12 + y * transform.m22 + transform.m42) / w)
        }
        XCTAssertTrue(shown.allSatisfy { $0.y >= 30 - 0.000_001 }, "\(shown)")
        XCTAssertTrue(shown.contains { abs($0.y - 30) < 0.000_001 }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.y > 40 }, "\(shown)")
    }

    func testPolygonFallsBackToUnpaddedBoundsNearTheCamera() {
        var transform = LoomTransform3D.identity
        transform.m24 = 0.01
        let points = LoomKeyframeMaskGeometry.polygon(
            CGRect(x: -1000, y: -1000, width: 2000, height: 2000),
            bounds: CGRect(x: 0, y: 0, width: 100, height: 60),
            anchor: CGPoint(x: 50, y: 30),
            transform: transform
        )
        XCTAssertEqual(points.count, 4)
        let fallbackExtent = extent(points)
        XCTAssertEqual(fallbackExtent.minX, 0, accuracy: 0.000_001)
        XCTAssertEqual(fallbackExtent.minY, 0, accuracy: 0.000_001)
        XCTAssertEqual(fallbackExtent.maxX, 100, accuracy: 0.000_001)
        XCTAssertEqual(fallbackExtent.maxY, 60, accuracy: 0.000_001)
    }

    func testSingularAndUnavailableProjectionsProduceNoMaskPolygon() {
        let empty = LoomTransform3D(
            m11: 0, m12: 0, m13: 0, m14: 0,
            m21: 0, m22: 0, m23: 0, m24: 0,
            m31: 0, m32: 0, m33: 0, m34: 0,
            m41: 0, m42: 0, m43: 0, m44: 1
        )
        XCTAssertEqual(LoomKeyframeMaskGeometry.polygon(CGRect(x: 0, y: 0, width: 10, height: 10), bounds: CGRect(x: 0, y: 0, width: 10, height: 10), anchor: CGPoint(x: 5, y: 5), transform: empty), [])
        var behind = LoomTransform3D.identity
        behind.m24 = 1
        XCTAssertEqual(LoomKeyframeMaskGeometry.polygon(CGRect(x: 0, y: 0, width: 10, height: 10), bounds: CGRect(x: 0, y: 0, width: 10, height: 10), anchor: CGPoint(x: 5, y: 5), transform: behind), [])
    }

    func testConjugationKeepsIdentityAndCommutingDiagonalTransforms() {
        let pivot = CGPoint(x: 17, y: 23)
        XCTAssertEqual(LoomKeyframeMaskGeometry.conjugated(.identity, scaleX: 2, scaleY: 3, pivot: pivot), .identity)
        XCTAssertEqual(LoomKeyframeMaskGeometry.conjugated(.identity, scaleX: 0, scaleY: 0, pivot: pivot), .identity)
        var mirror = LoomTransform3D.identity
        mirror.m11 = -1
        XCTAssertEqual(LoomKeyframeMaskGeometry.conjugated(mirror, scaleX: 2, scaleY: 1, pivot: .zero), mirror)
    }

    func testConjugationScalesTranslationAndRemovesDepthTerms() {
        var translation = LoomTransform3D.identity
        translation.m41 = 10
        translation.m42 = 20
        translation.m13 = 4
        translation.m23 = 5
        translation.m33 = 6
        translation.m43 = 7
        let result = LoomKeyframeMaskGeometry.conjugated(translation, scaleX: 2, scaleY: 4, pivot: .zero)
        XCTAssertEqual(result.m41, 20, accuracy: 0.000_001)
        XCTAssertEqual(result.m42, 80, accuracy: 0.000_001)
        XCTAssertEqual(result.m13, 0)
        XCTAssertEqual(result.m23, 0)
        XCTAssertEqual(result.m33, 1)
        XCTAssertEqual(result.m43, 0)
    }
}
