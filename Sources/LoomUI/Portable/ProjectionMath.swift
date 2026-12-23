import LoomGeometry

public enum LoomProjectionMath {
    public static func isAligned(_ upright: LoomTransform) -> Bool {
        let tolerance = 1e-7 * (abs(upright.a) + abs(upright.d))
        return upright.a > 0 && upright.d > 0 && abs(upright.b) <= tolerance && abs(upright.c) <= tolerance
    }

    public static func axisAlignedRect(_ value: LoomRect, local: LoomTransform) -> LoomRect {
        guard local.b == 0, local.c == 0 else { return value.applying(local) }
        let width = value.size.width * local.a, height = value.size.height * local.d
        let x = value.origin.x * local.a + local.tx, y = value.origin.y * local.d + local.ty
        return LoomRect(x: min(x, x + width), y: min(y, y + height), width: abs(width), height: abs(height))
    }

    public static func flattened(_ m: LoomTransform3D, around point: LoomPoint) -> LoomTransform {
        let w = m.m14 * point.x + m.m24 * point.y + m.m44
        guard m.m14 != 0 || m.m24 != 0 || m.m44 != 1, abs(w) > 1e-9 else {
            return LoomTransform(a: m.m11, b: m.m12, c: m.m21, d: m.m22, tx: m.m41, ty: m.m42)
        }
        let x = (m.m11 * point.x + m.m21 * point.y + m.m41) / w
        let y = (m.m12 * point.x + m.m22 * point.y + m.m42) / w
        let a = (m.m11 - x * m.m14) / w, b = (m.m12 - y * m.m14) / w
        let c = (m.m21 - x * m.m24) / w, d = (m.m22 - y * m.m24) / w
        return LoomTransform(a: a, b: b, c: c, d: d, tx: x - a * point.x - c * point.y, ty: y - b * point.x - d * point.y)
    }

    public static func facesAway(_ m: LoomTransform3D) -> Bool {
        let normal = m.m11 * m.m22 - m.m12 * m.m21
        let determinant = m.m11 * (m.m22 * m.m33 - m.m23 * m.m32) - m.m12 * (m.m21 * m.m33 - m.m23 * m.m31) + m.m13 * (m.m21 * m.m32 - m.m22 * m.m31)
        return normal * (determinant < 0 ? -1 : 1) < 0
    }
}
