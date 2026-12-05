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
        func record(_ name: String, _ ours: LoomTransform3D, _ theirs: CATransform3D) {
            let a = values(ours), b = values(theirs)
            var error: CGFloat = 0
            for (x, y) in zip(a, b) where x != y { error = max(error, abs(x - y) / max(1, abs(y))) }
            if error == 0 { exact[name, default: 0] += 1 }
            worst[name] = max(worst[name] ?? 0, error)
            XCTAssertLessThanOrEqual(error, 1e-12, name)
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
        }
        for name in worst.keys.sorted() {
            print("LoomTransform3D vs Core Animation:", name, "bit-exact", exact[name, default: 0], "of 2000, worst relative error", worst[name] ?? 0)
        }
    }
    #endif
}
