import Foundation
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

package struct LoomDecomposedTransform: Equatable {
    package var perspective: SIMD4<Double>
    package var translation: SIMD3<Double>
    package var scale: SIMD3<Double>
    package var skew: SIMD3<Double>
    package var quaternion: SIMD4<Double>

    @inline(__always) private static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }

    @inline(__always) private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    @inline(__always) private static func length(_ a: SIMD3<Double>) -> Double { dot(a, a).squareRoot() }

    package init?(_ m: LoomTransform3D) {
        guard m.m44 != 0 else { return nil }
        let n = 1 / Double(m.m44)
        var a0 = SIMD3(Double(m.m11), Double(m.m12), Double(m.m13)) * n
        var a1 = SIMD3(Double(m.m21), Double(m.m22), Double(m.m23)) * n
        var a2 = SIMD3(Double(m.m31), Double(m.m32), Double(m.m33)) * n
        let t = SIMD3(Double(m.m41), Double(m.m42), Double(m.m43)) * n
        let w = SIMD4(Double(m.m14), Double(m.m24), Double(m.m34), Double(m.m44)) * n
        let c0 = Self.cross(a1, a2), c1 = Self.cross(a2, a0), c2 = Self.cross(a0, a1)
        let det = Self.dot(a0, c0)
        guard det != 0 else { return nil }
        if w.x != 0 || w.y != 0 || w.z != 0 {
            let p = (c0 * w.x + c1 * w.y + c2 * w.z) / det
            perspective = SIMD4(p.x, p.y, p.z, w.w - Self.dot(t, p))
        } else {
            perspective = SIMD4(0, 0, 0, 1)
        }
        translation = t
        var s = SIMD3<Double>(0, 0, 0), k = SIMD3<Double>(0, 0, 0)
        s.x = Self.length(a0)
        a0 /= s.x
        k.x = Self.dot(a0, a1)
        a1 -= a0 * k.x
        s.y = Self.length(a1)
        a1 /= s.y
        k.x /= s.y
        k.y = Self.dot(a0, a2)
        a2 -= a0 * k.y
        k.z = Self.dot(a1, a2)
        a2 -= a1 * k.z
        s.z = Self.length(a2)
        a2 /= s.z
        k.y /= s.z
        k.z /= s.z
        if Self.dot(a0, Self.cross(a1, a2)) < 0 {
            s = -s
            a0 = -a0
            a1 = -a1
            a2 = -a2
        }
        scale = s
        skew = k
        var q = SIMD4(0.5 * max(1 + a0.x - a1.y - a2.z, 0).squareRoot(),
                      0.5 * max(1 - a0.x + a1.y - a2.z, 0).squareRoot(),
                      0.5 * max(1 - a0.x - a1.y + a2.z, 0).squareRoot(),
                      0.5 * max(1 + a0.x + a1.y + a2.z, 0).squareRoot())
        if a2.y > a1.z { q.x = -q.x }
        if a0.z > a2.x { q.y = -q.y }
        if a1.x > a0.y { q.z = -q.z }
        quaternion = q
    }

    package func recomposed() -> LoomTransform3D {
        let x = quaternion.x, y = quaternion.y, z = quaternion.z, w = quaternion.w
        let r0 = SIMD3(1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w))
        let r1 = SIMD3(2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w))
        let r2 = SIMD3(2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y))
        let a0 = r0 * scale.x
        let a1 = (r1 + r0 * skew.x) * scale.y
        let a2 = (r2 + r0 * skew.y + r1 * skew.z) * scale.z
        let p = SIMD3(perspective.x, perspective.y, perspective.z)
        let t = translation
        return LoomTransform3D(m11: CGFloat(a0.x), m12: CGFloat(a0.y), m13: CGFloat(a0.z), m14: CGFloat(Self.dot(a0, p)),
                               m21: CGFloat(a1.x), m22: CGFloat(a1.y), m23: CGFloat(a1.z), m24: CGFloat(Self.dot(a1, p)),
                               m31: CGFloat(a2.x), m32: CGFloat(a2.y), m33: CGFloat(a2.z), m34: CGFloat(Self.dot(a2, p)),
                               m41: CGFloat(t.x), m42: CGFloat(t.y), m43: CGFloat(t.z), m44: CGFloat(Self.dot(t, p) + perspective.w))
    }

    package func interpolated(to other: LoomDecomposedTransform, by f: Double) -> LoomDecomposedTransform {
        var r = self
        r.perspective = perspective + (other.perspective - perspective) * f
        r.translation = translation + (other.translation - translation) * f
        r.scale = scale + (other.scale - scale) * f
        r.skew = skew + (other.skew - skew) * f
        var target = other.quaternion
        var product = (quaternion * target).sum()
        if product < 0 {
            target = -target
            product = -product
        }
        product = min(product, 1)
        guard product < 1 else { return r }
        let theta = acos(product)
        let w = sin(f * theta) / (1 - product * product).squareRoot()
        r.quaternion = quaternion * (cos(f * theta) - product * w) + target * w
        return r
    }
}

package struct LoomTransformComponents: Equatable {
    package var translation: SIMD3<Double>
    package var scale: SIMD3<Double>
    package var rotation: SIMD3<Double>

    package init?(_ m: LoomTransform3D) {
        guard let d = LoomDecomposedTransform(m), d.perspective == SIMD4(0, 0, 0, 1),
              abs(d.skew.x) < 1e-9, abs(d.skew.y) < 1e-9, abs(d.skew.z) < 1e-9 else { return nil }
        let x = d.quaternion.x, y = d.quaternion.y, z = d.quaternion.z, w = d.quaternion.w
        let m11 = 1 - 2 * (y * y + z * z), m12 = 2 * (x * y + z * w), m13 = 2 * (x * z - y * w)
        let m23 = 2 * (y * z + x * w), m33 = 1 - 2 * (x * x + y * y)
        let b = asin(min(1, max(-1, -m13)))
        guard abs(cos(b)) > 1e-6 else { return nil }
        translation = d.translation
        scale = d.scale
        rotation = SIMD3(atan2(m23, m33), b, atan2(m12, m11))
    }

    package func recomposed() -> LoomTransform3D {
        let sa = sin(rotation.x), ca = cos(rotation.x), sb = sin(rotation.y), cb = cos(rotation.y), sc = sin(rotation.z), cc = cos(rotation.z)
        let a0 = SIMD3(cb * cc, cb * sc, -sb) * scale.x
        let a1 = SIMD3(sa * sb * cc - ca * sc, sa * sb * sc + ca * cc, sa * cb) * scale.y
        let a2 = SIMD3(ca * sb * cc + sa * sc, ca * sb * sc - sa * cc, ca * cb) * scale.z
        let t = translation
        return LoomTransform3D(m11: CGFloat(a0.x), m12: CGFloat(a0.y), m13: CGFloat(a0.z), m14: 0,
                               m21: CGFloat(a1.x), m22: CGFloat(a1.y), m23: CGFloat(a1.z), m24: 0,
                               m31: CGFloat(a2.x), m32: CGFloat(a2.y), m33: CGFloat(a2.z), m34: 0,
                               m41: CGFloat(t.x), m42: CGFloat(t.y), m43: CGFloat(t.z), m44: 1)
    }

    package subscript(component component: String) -> Double? {
        get {
            switch component {
            case "scale": return scale.sum() / 3
            case "scale.x": return scale.x
            case "scale.y": return scale.y
            case "scale.z": return scale.z
            case "rotation.x": return rotation.x
            case "rotation.y": return rotation.y
            case "rotation", "rotation.z": return rotation.z
            case "translation.x": return translation.x
            case "translation.y": return translation.y
            case "translation.z": return translation.z
            default: return nil
            }
        }
        set {
            guard let v = newValue else { return }
            switch component {
            case "scale": scale = SIMD3(v, v, v)
            case "scale.x": scale.x = v
            case "scale.y": scale.y = v
            case "scale.z": scale.z = v
            case "rotation.x": rotation.x = v
            case "rotation.y": rotation.y = v
            case "rotation", "rotation.z": rotation.z = v
            case "translation.x": translation.x = v
            case "translation.y": translation.y = v
            case "translation.z": translation.z = v
            default: break
            }
        }
    }
}

package enum LoomLayerGeometry {
    package static func frame(position: CGPoint, size: CGSize, anchor: CGPoint, anchorZ: CGFloat, transform m: LoomTransform3D) -> CGRect {
        let origin = CGPoint(x: -anchor.x * size.width, y: -anchor.y * size.height)
        if m == .identity { return CGRect(x: position.x + origin.x, y: position.y + origin.y, width: size.width, height: size.height) }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for corner in 0..<4 {
            let x = origin.x + (corner & 1 == 0 ? 0 : size.width), y = origin.y + (corner & 2 == 0 ? 0 : size.height), z = -anchorZ
            let w = x * m.m14 + y * m.m24 + z * m.m34 + m.m44
            guard w > 0 else { return .null }
            let px = (x * m.m11 + y * m.m21 + z * m.m31 + m.m41) / w, py = (x * m.m12 + y * m.m22 + z * m.m32 + m.m42) / w
            minX = min(minX, px); maxX = max(maxX, px); minY = min(minY, py); maxY = max(maxY, py)
        }
        return CGRect(x: position.x + minX, y: position.y + minY, width: maxX - minX, height: maxY - minY)
    }
}

extension LoomTransform3D: LoomAnimatable {
    package func interpolated(to other: LoomTransform3D, by fraction: Double) -> LoomTransform3D {
        guard let a = LoomDecomposedTransform(self), let b = LoomDecomposedTransform(other) else { return fraction < 0.5 ? self : other }
        return a.interpolated(to: b, by: fraction).recomposed()
    }

    package func adding(_ other: LoomTransform3D) -> LoomTransform3D { other.concatenating(self) }
}

#if canImport(QuartzCore)
extension LoomTransform3D {
    package init(_ t: CATransform3D) {
        self.init(m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14, m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
                  m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34, m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44)
    }

    package var caTransform: CATransform3D {
        CATransform3D(m11: m11, m12: m12, m13: m13, m14: m14, m21: m21, m22: m22, m23: m23, m24: m24,
                      m31: m31, m32: m32, m33: m33, m34: m34, m41: m41, m42: m42, m43: m43, m44: m44)
    }
}

extension CATransform3D: LoomAnimatable {
    package func interpolated(to other: CATransform3D, by fraction: Double) -> CATransform3D {
        LoomTransform3D(self).interpolated(to: LoomTransform3D(other), by: fraction).caTransform
    }

    package func adding(_ other: CATransform3D) -> CATransform3D { LoomTransform3D(self).adding(LoomTransform3D(other)).caTransform }
}
#else
extension LoomTransform3D {
    package init(_ t: LoomTransform3D) { self = t }

    package var caTransform: LoomTransform3D { self }
}
#endif

package struct LoomColorValue: Hashable, LoomAnimatable {
    package var red: Double
    package var green: Double
    package var blue: Double
    package var alpha: Double

    package init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    package func interpolated(to other: LoomColorValue, by f: Double) -> LoomColorValue {
        LoomColorValue(red: red + (other.red - red) * f, green: green + (other.green - green) * f,
                       blue: blue + (other.blue - blue) * f, alpha: alpha + (other.alpha - alpha) * f)
    }

    package func adding(_ other: LoomColorValue) -> LoomColorValue {
        LoomColorValue(red: red + other.red, green: green + other.green, blue: blue + other.blue, alpha: alpha + other.alpha)
    }
}
