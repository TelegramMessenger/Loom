import Foundation
import LoomCore
import LoomGeometry

struct LoomTransformTween {
    let from: LoomTransform3D
    let to: LoomTransform3D
    let start: Double
    let curve: LoomCurve

    func hasEnded(at now: Double) -> Bool { now >= start + curve.delay + curve.duration }

    func value(at now: Double) -> LoomTransform3D {
        let progress = CGFloat(curve.progress(at: now - start))
        return progress >= 1 ? to : LoomTransformTween.mix(from, to, progress)
    }

    static func mix(_ a: LoomTransform3D, _ b: LoomTransform3D, _ k: CGFloat) -> LoomTransform3D {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        return LoomTransform3D(
            m11: m(a.m11, b.m11), m12: m(a.m12, b.m12), m13: m(a.m13, b.m13), m14: m(a.m14, b.m14),
            m21: m(a.m21, b.m21), m22: m(a.m22, b.m22), m23: m(a.m23, b.m23), m24: m(a.m24, b.m24),
            m31: m(a.m31, b.m31), m32: m(a.m32, b.m32), m33: m(a.m33, b.m33), m34: m(a.m34, b.m34),
            m41: m(a.m41, b.m41), m42: m(a.m42, b.m42), m43: m(a.m43, b.m43), m44: m(a.m44, b.m44))
    }
}
