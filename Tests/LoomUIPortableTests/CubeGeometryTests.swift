import XCTest
import LoomGeometry
@testable import LoomUI

final class CubeGeometryTests: XCTestCase {
    func testCubeFaceTransformsMatchCoreAnimationMatrixOrder() {
        let right = LoomCubeGeometry.faceTransform(index: 1, width: 100, direction: 1)
        XCTAssertEqual(right.m11, 0, accuracy: 0.000001)
        XCTAssertEqual(right.m13, 1, accuracy: 0.000001)
        XCTAssertEqual(right.m31, -1, accuracy: 0.000001)
        XCTAssertEqual(right.m41, -50, accuracy: 0.000001)
        XCTAssertEqual(right.m43, -50, accuracy: 0.000001)

        let left = LoomCubeGeometry.faceTransform(index: 1, width: 100, direction: -1)
        XCTAssertEqual(left.m11, 0, accuracy: 0.000001)
        XCTAssertEqual(left.m13, -1, accuracy: 0.000001)
        XCTAssertEqual(left.m31, 1, accuracy: 0.000001)
        XCTAssertEqual(left.m41, 50, accuracy: 0.000001)
        XCTAssertEqual(left.m43, -50, accuracy: 0.000001)
        XCTAssertEqual(LoomCubeGeometry.faceTransform(index: 0, width: 100, direction: 1), .identity)
    }

    func testCubeSublayerTransformPlacesAnEndpointInsideThePerspectiveBox() {
        let t = LoomCubeGeometry.sublayerTransform(progress: 1, direction: 1, half: 50)
        XCTAssertEqual(t.m11, 0, accuracy: 0.000001)
        XCTAssertEqual(t.m13, -1, accuracy: 0.000001)
        XCTAssertEqual(t.m31, 1, accuracy: 0.000001)
        XCTAssertEqual(t.m41, 50, accuracy: 0.000001)
        XCTAssertEqual(t.m43, -50, accuracy: 0.000001)
        XCTAssertEqual(t.m44, 1 + 50 / 3500, accuracy: 0.000001)
    }

    func testCubePivotRestoresTranslationAroundThePivot() {
        let base = LoomTransform3D.identity.scaledBy(x: 2, y: 3, z: 4)
        XCTAssertEqual(LoomCubeGeometry.pivoted(base, dx: 0, dy: 0), base)
        let pivoted = LoomCubeGeometry.pivoted(base, dx: 10, dy: 20)
        XCTAssertEqual(pivoted.m11, 2, accuracy: 0.000001)
        XCTAssertEqual(pivoted.m22, 3, accuracy: 0.000001)
        XCTAssertEqual(pivoted.m33, 4, accuracy: 0.000001)
        XCTAssertEqual(pivoted.m41, -10, accuracy: 0.000001)
        XCTAssertEqual(pivoted.m42, -40, accuracy: 0.000001)
    }
}
