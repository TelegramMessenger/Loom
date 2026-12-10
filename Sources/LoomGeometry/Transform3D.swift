#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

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

    public init(affine m: CGAffineTransform) {
        self.init(m11: m.a, m12: m.b, m13: 0, m14: 0, m21: m.c, m22: m.d, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: m.tx, m42: m.ty, m43: 0, m44: 1)
    }

    public init(rotationAngle angle: CGFloat, x: CGFloat, y: CGFloat, z: CGFloat) {
        let length = (x * x + y * y + z * z).squareRoot()
        guard length > 0, length.isFinite else {
            self.init()
            return
        }
        let ux = x / length, uy = y / length, uz = z / length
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

    public init(translationX tx: CGFloat, y ty: CGFloat, z tz: CGFloat) {
        self.init()
        m41 = tx
        m42 = ty
        m43 = tz
    }

    public init(scaleX sx: CGFloat, y sy: CGFloat, z sz: CGFloat) {
        self.init()
        m11 = sx
        m22 = sy
        m33 = sz
    }

    public var isAffine: Bool {
        m13 == 0 && m14 == 0 && m23 == 0 && m24 == 0 && m31 == 0 && m32 == 0 && m33 == 1 && m34 == 0 && m43 == 0 && m44 == 1
    }

    public var affineTransform: CGAffineTransform {
        CGAffineTransform(a: m11, b: m12, c: m21, d: m22, tx: m41, ty: m42)
    }

    public var determinant: CGFloat {
        let e0 = Double(m11), e1 = Double(m12), e2 = Double(m13), e3 = Double(m14)
        let e4 = Double(m21), e5 = Double(m22), e6 = Double(m23), e7 = Double(m24)
        let e8 = Double(m31), e9 = Double(m32), e10 = Double(m33), e11 = Double(m34)
        let e12 = Double(m41), e13 = Double(m42), e14 = Double(m43), e15 = Double(m44)
        let i0: Double = e5 * e10 * e15 - e5 * e11 * e14 - e9 * e6 * e15 + e9 * e7 * e14 + e13 * e6 * e11 - e13 * e7 * e10
        let i4: Double = -e4 * e10 * e15 + e4 * e11 * e14 + e8 * e6 * e15 - e8 * e7 * e14 - e12 * e6 * e11 + e12 * e7 * e10
        let i8: Double = e4 * e9 * e15 - e4 * e11 * e13 - e8 * e5 * e15 + e8 * e7 * e13 + e12 * e5 * e11 - e12 * e7 * e9
        let i12: Double = -e4 * e9 * e14 + e4 * e10 * e13 + e8 * e5 * e14 - e8 * e6 * e13 - e12 * e5 * e10 + e12 * e6 * e9
        return CGFloat(e0 * i0 + e1 * i4 + e2 * i8 + e3 * i12)
    }

    public func inverted() -> LoomTransform3D {
        let e0 = Double(m11), e1 = Double(m12), e2 = Double(m13), e3 = Double(m14)
        let e4 = Double(m21), e5 = Double(m22), e6 = Double(m23), e7 = Double(m24)
        let e8 = Double(m31), e9 = Double(m32), e10 = Double(m33), e11 = Double(m34)
        let e12 = Double(m41), e13 = Double(m42), e14 = Double(m43), e15 = Double(m44)
        let i0: Double = e5 * e10 * e15 - e5 * e11 * e14 - e9 * e6 * e15 + e9 * e7 * e14 + e13 * e6 * e11 - e13 * e7 * e10
        let i4: Double = -e4 * e10 * e15 + e4 * e11 * e14 + e8 * e6 * e15 - e8 * e7 * e14 - e12 * e6 * e11 + e12 * e7 * e10
        let i8: Double = e4 * e9 * e15 - e4 * e11 * e13 - e8 * e5 * e15 + e8 * e7 * e13 + e12 * e5 * e11 - e12 * e7 * e9
        let i12: Double = -e4 * e9 * e14 + e4 * e10 * e13 + e8 * e5 * e14 - e8 * e6 * e13 - e12 * e5 * e10 + e12 * e6 * e9
        let det: Double = e0 * i0 + e1 * i4 + e2 * i8 + e3 * i12
        guard det != 0, det.isFinite else { return self }
        let i1: Double = -e1 * e10 * e15 + e1 * e11 * e14 + e9 * e2 * e15 - e9 * e3 * e14 - e13 * e2 * e11 + e13 * e3 * e10
        let i5: Double = e0 * e10 * e15 - e0 * e11 * e14 - e8 * e2 * e15 + e8 * e3 * e14 + e12 * e2 * e11 - e12 * e3 * e10
        let i9: Double = -e0 * e9 * e15 + e0 * e11 * e13 + e8 * e1 * e15 - e8 * e3 * e13 - e12 * e1 * e11 + e12 * e3 * e9
        let i13: Double = e0 * e9 * e14 - e0 * e10 * e13 - e8 * e1 * e14 + e8 * e2 * e13 + e12 * e1 * e10 - e12 * e2 * e9
        let i2: Double = e1 * e6 * e15 - e1 * e7 * e14 - e5 * e2 * e15 + e5 * e3 * e14 + e13 * e2 * e7 - e13 * e3 * e6
        let i6: Double = -e0 * e6 * e15 + e0 * e7 * e14 + e4 * e2 * e15 - e4 * e3 * e14 - e12 * e2 * e7 + e12 * e3 * e6
        let i10: Double = e0 * e5 * e15 - e0 * e7 * e13 - e4 * e1 * e15 + e4 * e3 * e13 + e12 * e1 * e7 - e12 * e3 * e5
        let i14: Double = -e0 * e5 * e14 + e0 * e6 * e13 + e4 * e1 * e14 - e4 * e2 * e13 - e12 * e1 * e6 + e12 * e2 * e5
        let i3: Double = -e1 * e6 * e11 + e1 * e7 * e10 + e5 * e2 * e11 - e5 * e3 * e10 - e9 * e2 * e7 + e9 * e3 * e6
        let i7: Double = e0 * e6 * e11 - e0 * e7 * e10 - e4 * e2 * e11 + e4 * e3 * e10 + e8 * e2 * e7 - e8 * e3 * e6
        let i11: Double = -e0 * e5 * e11 + e0 * e7 * e9 + e4 * e1 * e11 - e4 * e3 * e9 - e8 * e1 * e7 + e8 * e3 * e5
        let i15: Double = e0 * e5 * e10 - e0 * e6 * e9 - e4 * e1 * e10 + e4 * e2 * e9 + e8 * e1 * e6 - e8 * e2 * e5
        let s = 1 / det
        return LoomTransform3D(
            m11: CGFloat(i0 * s), m12: CGFloat(i1 * s), m13: CGFloat(i2 * s), m14: CGFloat(i3 * s),
            m21: CGFloat(i4 * s), m22: CGFloat(i5 * s), m23: CGFloat(i6 * s), m24: CGFloat(i7 * s),
            m31: CGFloat(i8 * s), m32: CGFloat(i9 * s), m33: CGFloat(i10 * s), m34: CGFloat(i11 * s),
            m41: CGFloat(i12 * s), m42: CGFloat(i13 * s), m43: CGFloat(i14 * s), m44: CGFloat(i15 * s)
        )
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

public func CATransform3DIsAffine(_ t: CATransform3D) -> Bool { t.isAffine }

public func CATransform3DGetAffineTransform(_ t: CATransform3D) -> CGAffineTransform { t.affineTransform }

public func CATransform3DInvert(_ t: CATransform3D) -> CATransform3D { t.inverted() }

public func CATransform3DEqualToTransform(_ a: CATransform3D, _ b: CATransform3D) -> Bool { a == b }

public func CATransform3DMakeTranslation(_ tx: CGFloat, _ ty: CGFloat, _ tz: CGFloat) -> CATransform3D {
    LoomTransform3D(translationX: tx, y: ty, z: tz)
}

public func CATransform3DMakeScale(_ sx: CGFloat, _ sy: CGFloat, _ sz: CGFloat) -> CATransform3D {
    LoomTransform3D(scaleX: sx, y: sy, z: sz)
}

public func CATransform3DMakeRotation(_ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    LoomTransform3D(rotationAngle: angle, x: x, y: y, z: z)
}
#endif
