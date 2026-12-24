import Foundation

public struct LoomTransform3D: Equatable, Sendable {
    public var m11: CGFloat, m12: CGFloat, m13: CGFloat, m14: CGFloat
    public var m21: CGFloat, m22: CGFloat, m23: CGFloat, m24: CGFloat
    public var m31: CGFloat, m32: CGFloat, m33: CGFloat, m34: CGFloat
    public var m41: CGFloat, m42: CGFloat, m43: CGFloat, m44: CGFloat

    public init(
        m11: CGFloat, m12: CGFloat, m13: CGFloat, m14: CGFloat,
        m21: CGFloat, m22: CGFloat, m23: CGFloat, m24: CGFloat,
        m31: CGFloat, m32: CGFloat, m33: CGFloat, m34: CGFloat,
        m41: CGFloat, m42: CGFloat, m43: CGFloat, m44: CGFloat
    ) {
        self.m11 = m11; self.m12 = m12; self.m13 = m13; self.m14 = m14
        self.m21 = m21; self.m22 = m22; self.m23 = m23; self.m24 = m24
        self.m31 = m31; self.m32 = m32; self.m33 = m33; self.m34 = m34
        self.m41 = m41; self.m42 = m42; self.m43 = m43; self.m44 = m44
    }

    public init() {
        self.init(m11: 1, m12: 0, m13: 0, m14: 0, m21: 0, m22: 1, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1)
    }

    public static let identity = LoomTransform3D()

    public var isIdentity: Bool { self == .identity }

    public init(affine m: LoomTransform) {
        self.init(m11: m.a, m12: m.b, m13: 0, m14: 0, m21: m.c, m22: m.d, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: m.tx, m42: m.ty, m43: 0, m44: 1)
    }

    public init(rotationAngle angle: CGFloat, x: CGFloat, y: CGFloat, z: CGFloat) {
        let scale = max(abs(x), abs(y), abs(z))
        guard scale > 0, x.isFinite, y.isFinite, z.isFinite else {
            self.init()
            return
        }
        let sx = x / scale, sy = y / scale, sz = z / scale
        let length = (sx * sx + sy * sy + sz * sz).squareRoot()
        let ux = sx / length, uy = sy / length, uz = sz / length
        let sine = CGFloat(sin(Double(angle)))
        let cosine = CGFloat(cos(Double(angle)))
        let rest = 1 - cosine
        self.init(
            m11: ux * ux * rest + cosine, m12: ux * uy * rest + uz * sine, m13: ux * uz * rest - uy * sine, m14: 0,
            m21: ux * uy * rest - uz * sine, m22: uy * uy * rest + cosine, m23: uy * uz * rest + ux * sine, m24: 0,
            m31: ux * uz * rest + uy * sine, m32: uy * uz * rest - ux * sine, m33: uz * uz * rest + cosine, m34: 0,
            m41: 0, m42: 0, m43: 0, m44: 1
        )
    }

    public func interpolated(to b: LoomTransform3D, by k: CGFloat) -> LoomTransform3D {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * k }
        return LoomTransform3D(
            m11: m(m11, b.m11), m12: m(m12, b.m12), m13: m(m13, b.m13), m14: m(m14, b.m14),
            m21: m(m21, b.m21), m22: m(m22, b.m22), m23: m(m23, b.m23), m24: m(m24, b.m24),
            m31: m(m31, b.m31), m32: m(m32, b.m32), m33: m(m33, b.m33), m34: m(m34, b.m34),
            m41: m(m41, b.m41), m42: m(m42, b.m42), m43: m(m43, b.m43), m44: m(m44, b.m44))
    }

    public func concatenating(_ b: LoomTransform3D) -> LoomTransform3D {
        let a = self
        return LoomTransform3D(
            m11: a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31 + a.m14 * b.m41,
            m12: a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32 + a.m14 * b.m42,
            m13: a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33 + a.m14 * b.m43,
            m14: a.m11 * b.m14 + a.m12 * b.m24 + a.m13 * b.m34 + a.m14 * b.m44,
            m21: a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31 + a.m24 * b.m41,
            m22: a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32 + a.m24 * b.m42,
            m23: a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33 + a.m24 * b.m43,
            m24: a.m21 * b.m14 + a.m22 * b.m24 + a.m23 * b.m34 + a.m24 * b.m44,
            m31: a.m31 * b.m11 + a.m32 * b.m21 + a.m33 * b.m31 + a.m34 * b.m41,
            m32: a.m31 * b.m12 + a.m32 * b.m22 + a.m33 * b.m32 + a.m34 * b.m42,
            m33: a.m31 * b.m13 + a.m32 * b.m23 + a.m33 * b.m33 + a.m34 * b.m43,
            m34: a.m31 * b.m14 + a.m32 * b.m24 + a.m33 * b.m34 + a.m34 * b.m44,
            m41: a.m41 * b.m11 + a.m42 * b.m21 + a.m43 * b.m31 + a.m44 * b.m41,
            m42: a.m41 * b.m12 + a.m42 * b.m22 + a.m43 * b.m32 + a.m44 * b.m42,
            m43: a.m41 * b.m13 + a.m42 * b.m23 + a.m43 * b.m33 + a.m44 * b.m43,
            m44: a.m41 * b.m14 + a.m42 * b.m24 + a.m43 * b.m34 + a.m44 * b.m44
        )
    }

    public func translatedBy(x: CGFloat, y: CGFloat, z: CGFloat) -> LoomTransform3D {
        var t = self
        t.m41 = x * m11 + y * m21 + z * m31 + m41
        t.m42 = x * m12 + y * m22 + z * m32 + m42
        t.m43 = x * m13 + y * m23 + z * m33 + m43
        t.m44 = x * m14 + y * m24 + z * m34 + m44
        return t
    }

    public func scaledBy(x: CGFloat, y: CGFloat, z: CGFloat) -> LoomTransform3D {
        var t = self
        t.m11 *= x; t.m12 *= x; t.m13 *= x; t.m14 *= x
        t.m21 *= y; t.m22 *= y; t.m23 *= y; t.m24 *= y
        t.m31 *= z; t.m32 *= z; t.m33 *= z; t.m34 *= z
        return t
    }

    public func rotatedBy(angle: CGFloat, x: CGFloat, y: CGFloat, z: CGFloat) -> LoomTransform3D {
        LoomTransform3D(rotationAngle: angle, x: x, y: y, z: z).concatenating(self)
    }
}

#if !canImport(QuartzCore)
public typealias CATransform3D = LoomTransform3D

public let CATransform3DIdentity = LoomTransform3D.identity

public func CATransform3DIsIdentity(_ t: CATransform3D) -> Bool { t.isIdentity }

public func CATransform3DConcat(_ a: CATransform3D, _ b: CATransform3D) -> CATransform3D { a.concatenating(b) }

public func CATransform3DTranslate(_ t: CATransform3D, _ tx: CGFloat, _ ty: CGFloat, _ tz: CGFloat) -> CATransform3D {
    t.translatedBy(x: tx, y: ty, z: tz)
}

public func CATransform3DScale(_ t: CATransform3D, _ sx: CGFloat, _ sy: CGFloat, _ sz: CGFloat) -> CATransform3D {
    t.scaledBy(x: sx, y: sy, z: sz)
}

public func CATransform3DRotate(_ t: CATransform3D, _ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    t.rotatedBy(angle: angle, x: x, y: y, z: z)
}

public func CATransform3DMakeAffineTransform(_ m: CGAffineTransform) -> CATransform3D { LoomTransform3D(affine: m) }
#endif
