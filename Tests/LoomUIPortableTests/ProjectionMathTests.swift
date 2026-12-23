import LoomGeometry
import XCTest
@testable import LoomUI

final class ProjectionMathTests: XCTestCase {
    func testAlignmentAcceptsOnlyPositiveAxisAlignedTransforms() {
        XCTAssertTrue(LoomProjectionMath.isAligned(.identity))
        XCTAssertTrue(LoomProjectionMath.isAligned(LoomTransform(a: 2, b: 0, c: 0, d: 0.5, tx: 10, ty: -3)))
        XCTAssertFalse(LoomProjectionMath.isAligned(LoomTransform(a: -1, b: 0, c: 0, d: 1, tx: 0, ty: 0)))
        XCTAssertFalse(LoomProjectionMath.isAligned(LoomTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)))
        XCTAssertFalse(LoomProjectionMath.isAligned(LoomTransform(a: 0.707, b: 0.707, c: -0.707, d: 0.707, tx: 0, ty: 0)))
        XCTAssertTrue(LoomProjectionMath.isAligned(LoomTransform(a: 1, b: 1e-9, c: -1e-9, d: 1, tx: 0, ty: 0)))
    }

    func testAxisAlignedRectScalesAndStandardizes() {
        let rect = LoomRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(LoomProjectionMath.axisAlignedRect(rect, local: LoomTransform(a: 2, b: 0, c: 0, d: 3, tx: 5, ty: -5)),
                       LoomRect(x: 25, y: 55, width: 60, height: 120))
        let mirrored = LoomProjectionMath.axisAlignedRect(rect, local: LoomTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0))
        XCTAssertEqual(mirrored, LoomRect(x: -40, y: -60, width: 30, height: 40))
    }

    func testAxisAlignedRectFallsBackToTheFullTransform() {
        let rect = LoomRect(x: 0, y: 0, width: 10, height: 10)
        let rotated = LoomTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        XCTAssertEqual(LoomProjectionMath.axisAlignedRect(rect, local: rotated), rect.applying(rotated))
    }

    func testFlattenedKeepsTheAffinePartForPlainMatrices() {
        let m = LoomTransform3D(m11: 2, m12: 0, m13: 0, m14: 0,
                                m21: 0, m22: 3, m23: 0, m24: 0,
                                m31: 0, m32: 0, m33: 1, m34: 0,
                                m41: 5, m42: 7, m43: 0, m44: 1)
        XCTAssertEqual(LoomProjectionMath.flattened(m, around: LoomPoint(x: 4, y: 5)),
                       LoomTransform(a: 2, b: 0, c: 0, d: 3, tx: 5, ty: 7))
    }

    func testFlattenedDividesByTheProjectedWeight() {
        let m = LoomTransform3D(m11: 1, m12: 0, m13: 0, m14: 0.01,
                                m21: 0, m22: 1, m23: 0, m24: 0,
                                m31: 0, m32: 0, m33: 1, m34: 0,
                                m41: 0, m42: 0, m43: 0, m44: 1)
        let flat = LoomProjectionMath.flattened(m, around: LoomPoint(x: 100, y: 0))
        XCTAssertEqual(flat.a, 0.25, accuracy: 1e-9)
        XCTAssertEqual(flat.tx, 25, accuracy: 1e-9)
    }

    func testFacesAwayFollowsTheWindingOfTheMatrix() {
        XCTAssertFalse(LoomProjectionMath.facesAway(.identity))
        let turned = LoomTransform3D(m11: -1, m12: 0, m13: 0, m14: 0,
                                    m21: 0, m22: 1, m23: 0, m24: 0,
                                    m31: 0, m32: 0, m33: -1, m34: 0,
                                    m41: 0, m42: 0, m43: 0, m44: 1)
        XCTAssertTrue(LoomProjectionMath.facesAway(turned))
        XCTAssertTrue(LoomProjectionMath.facesAway(turned.scaledBy(x: 1, y: -1, z: 1)))
    }
}
