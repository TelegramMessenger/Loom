import Foundation
import XCTest
@testable import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class Transform3DTests: XCTestCase {
    func testTranslateScaleAndRotateComposeLikeRowVectors() {
        let t = LoomTransform3D.identity.translatedBy(x: 10, y: 20, z: 0).scaledBy(x: 2, y: 3, z: 1)
        XCTAssertEqual(t.m11, 2)
        XCTAssertEqual(t.m22, 3)
        XCTAssertEqual(t.m41, 10)
        XCTAssertEqual(t.m42, 20)
        let quarter = LoomTransform3D.identity.rotatedBy(angle: .pi / 2, x: 0, y: 0, z: 2)
        XCTAssertEqual(quarter.m12, 1)
        XCTAssertEqual(quarter.m21, -1)
        XCTAssertEqual(quarter.m11, 0, accuracy: 1e-15)
        XCTAssertEqual(LoomTransform3D.identity.rotatedBy(angle: 1, x: 0, y: 0, z: 0), .identity)
        let affine = LoomTransform3D(affine: CGAffineTransform(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6))
        XCTAssertEqual([affine.m11, affine.m12, affine.m21, affine.m22, affine.m41, affine.m42, affine.m33, affine.m44], [1, 2, 3, 4, 5, 6, 1, 1])
        XCTAssertTrue(affine.concatenating(.identity) == affine && LoomTransform3D.identity.concatenating(affine) == affine)
    }

    func testInverseUndoesTheTransform() {
        let t = LoomTransform3D(rotationAngle: 0.7, x: 1, y: 2, z: 3).translatedBy(x: 10, y: -4, z: 2).scaledBy(x: 2, y: 3, z: 1)
        let p = t.concatenating(t.inverted())
        let product = [p.m11, p.m12, p.m13, p.m14, p.m21, p.m22, p.m23, p.m24, p.m31, p.m32, p.m33, p.m34, p.m41, p.m42, p.m43, p.m44]
        let identity: [CGFloat] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
        for (x, y) in zip(product, identity) { XCTAssertEqual(x, y, accuracy: 1e-12) }
        let flat = LoomTransform3D(scaleX: 0, y: 1, z: 1)
        XCTAssertEqual(flat.inverted(), flat)
        XCTAssertEqual(flat.determinant, 0)
        XCTAssertEqual(LoomTransform3D(scaleX: 2, y: 3, z: 4).translatedBy(x: 5, y: 6, z: 7).determinant, 24)
        XCTAssertEqual(t.determinant, 6, accuracy: 1e-12)
        XCTAssertTrue(LoomTransform3D(translationX: 3, y: 4, z: 0).isAffine)
        XCTAssertFalse(LoomTransform3D(translationX: 0, y: 0, z: 1).isAffine)
        let affine = CGAffineTransform(a: 1, b: 2, c: 3, d: 4, tx: 5, ty: 6)
        XCTAssertEqual(LoomTransform3D(affine: affine).affineTransform, affine)
    }

    #if canImport(QuartzCore)
    private func values(_ t: CATransform3D) -> [CGFloat] {
        [t.m11, t.m12, t.m13, t.m14, t.m21, t.m22, t.m23, t.m24, t.m31, t.m32, t.m33, t.m34, t.m41, t.m42, t.m43, t.m44]
    }

    private func values(_ t: LoomTransform3D) -> [CGFloat] {
        [t.m11, t.m12, t.m13, t.m14, t.m21, t.m22, t.m23, t.m24, t.m31, t.m32, t.m33, t.m34, t.m41, t.m42, t.m43, t.m44]
    }

    private func loom(_ t: CATransform3D) -> LoomTransform3D {
        LoomTransform3D(m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14, m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
                        m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34, m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44)
    }

    func testMatchesCoreAnimation() {
        var generator = SystemRandomNumberGenerator()
        func random(_ range: ClosedRange<CGFloat>) -> CGFloat { CGFloat.random(in: range, using: &generator) }
        var exact = [String: Int]()
        var worst = [String: CGFloat]()
        func record(_ name: String, _ ours: LoomTransform3D, _ theirs: CATransform3D, tolerance: CGFloat = 1e-12) {
            let a = values(ours), b = values(theirs)
            var error: CGFloat = 0
            for (x, y) in zip(a, b) where x != y { error = max(error, abs(x - y) / max(1, abs(y))) }
            if error == 0 { exact[name, default: 0] += 1 }
            worst[name] = max(worst[name] ?? 0, error)
            XCTAssertLessThanOrEqual(error, tolerance, name)
        }
        for _ in 0..<2000 {
            var base = CATransform3DIdentity
            base.m34 = -1 / random(100...1000)
            base = CATransform3DRotate(base, random(-3...3), random(-1...1), random(-1...1), random(-1...1))
            base = CATransform3DTranslate(base, random(-50...50), random(-50...50), 0)
            let ours = loom(base)
            let tx = random(-200...200), ty = random(-200...200), tz = random(-20...20)
            let sx = random(-3...3), sy = random(-3...3), sz = random(0.5...2)
            let angle = random(-7...7), x = random(-1...1), y = random(-1...1), z = random(-1...1)
            let other = CATransform3DRotate(CATransform3DMakeTranslation(tx, ty, 0), angle, 0, 0, 1)
            record("translate", ours.translatedBy(x: tx, y: ty, z: tz), CATransform3DTranslate(base, tx, ty, tz))
            record("scale", ours.scaledBy(x: sx, y: sy, z: sz), CATransform3DScale(base, sx, sy, sz))
            record("rotate", ours.rotatedBy(angle: angle, x: x, y: y, z: z), CATransform3DRotate(base, angle, x, y, z))
            record("rotate z", ours.rotatedBy(angle: angle, x: 0, y: 0, z: 1), CATransform3DRotate(base, angle, 0, 0, 1))
            record("concat", ours.concatenating(loom(other)), CATransform3DConcat(base, other))
            record("affine", LoomTransform3D(affine: CGAffineTransform(a: sx, b: tx, c: ty, d: sy, tx: tz, ty: angle)),
                   CATransform3DMakeAffineTransform(CGAffineTransform(a: sx, b: tx, c: ty, d: sy, tx: tz, ty: angle)))
            record("make translation", LoomTransform3D(translationX: tx, y: ty, z: tz), CATransform3DMakeTranslation(tx, ty, tz))
            record("make scale", LoomTransform3D(scaleX: sx, y: sy, z: sz), CATransform3DMakeScale(sx, sy, sz))
            record("invert", ours.inverted(), CATransform3DInvert(base), tolerance: 1e-9)
            let flat = CATransform3DMakeAffineTransform(CGAffineTransform(a: sx, b: tx, c: ty, d: sy, tx: tz, ty: angle))
            XCTAssertEqual(ours.isAffine, CATransform3DIsAffine(base))
            XCTAssertEqual(loom(flat).isAffine, CATransform3DIsAffine(flat))
            XCTAssertEqual(loom(flat).affineTransform, CATransform3DGetAffineTransform(flat))
        }
        let singular = CATransform3DMakeScale(0, 1, 1)
        XCTAssertEqual(values(loom(singular).inverted()), values(CATransform3DInvert(singular)))
        for name in worst.keys.sorted() {
            print("LoomTransform3D vs Core Animation:", name, "bit-exact", exact[name, default: 0], "of 2000, worst relative error", worst[name] ?? 0)
        }
    }
    #endif
}
