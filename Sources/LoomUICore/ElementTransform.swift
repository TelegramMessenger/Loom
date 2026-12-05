import Foundation
import LoomCore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

package enum LoomElementTransform {
    package static func anchorPoint(_ e: Element) -> CGPoint {
        e.style.anchor == .null || e.kind.isScroll ? CGPoint(x: 0.5, y: 0.5) : anchor(e.style.anchor)
    }

    package static func local(_ e: Element, _ s: ElementStyle, pose: Bool) -> CATransform3D? {
        let r3 = s.rotation3D, tm = s.transform
        var rotation3D: CATransform3D?
        if case .null = r3 {} else { rotation3D = Self.rotation3D(r3) }
        var matrix: CATransform3D?
        if case .null = tm {} else if e.kind != .scene3D { matrix = Self.matrix(tm) }
        let offsetX = pose ? s.offsetX : 0, offsetY = pose ? s.offsetY : 0, rotation = pose ? s.rotation : 0
        let sx = s.scale * s.scaleX, sy = s.scale * s.scaleY
        guard offsetX != 0 || offsetY != 0 || sx != 1 || sy != 1 || rotation != 0 || rotation3D != nil || matrix != nil else { return nil }
        var t = CATransform3DIdentity
        if offsetX != 0 || offsetY != 0 { t = CATransform3DTranslate(t, offsetX, offsetY, 0) }
        if sx != 1 || sy != 1 { t = CATransform3DScale(t, sx, sy, 1) }
        if rotation != 0 { t = CATransform3DRotate(t, rotation * .pi / 180, 0, 0, 1) }
        if let r = rotation3D { t = CATransform3DConcat(r, t) }
        if let m = matrix { t = CATransform3DConcat(m, t) }
        return t
    }

    package static func rotation3D(_ v: Value) -> CATransform3D? {
        let angle = number(field(v, "value") ?? field(v, "angle") ?? v) ?? 0
        guard angle != 0 else { return nil }
        let axis = (field(v, "axis")?.text ?? "y").lowercased()
        let perspective = number(field(v, "perspective")) ?? 500
        var t = CATransform3DIdentity
        if perspective > 0 { t.m34 = -1 / perspective }
        let r = angle * .pi / 180
        switch axis {
        case "x": return CATransform3DRotate(t, r, 1, 0, 0)
        case "z": return CATransform3DRotate(t, r, 0, 0, 1)
        default: return CATransform3DRotate(t, r, 0, 1, 0)
        }
    }

    package static func matrix(_ v: Value) -> CATransform3D? {
        let list: [Value]
        switch v {
        case let .list(l): list = l
        case let .record(r):
            guard case let .list(l)? = r["matrix"] ?? r["value"] else { return nil }
            list = l
        default: return nil
        }
        let n = list.map { CGFloat($0.asDouble ?? 0) }
        if n.count == 6 {
            return CATransform3DMakeAffineTransform(CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]))
        }
        guard n.count == 16 else { return nil }
        return CATransform3D(m11: n[0], m12: n[1], m13: n[2], m14: n[3], m21: n[4], m22: n[5], m23: n[6], m24: n[7], m31: n[8], m32: n[9], m33: n[10], m34: n[11], m41: n[12], m42: n[13], m43: n[14], m44: n[15])
    }

    package static func anchor(_ v: Value) -> CGPoint {
        switch v {
        case let .record(r):
            return CGPoint(x: CGFloat(r["x"]?.asDouble ?? 0.5), y: CGFloat(r["y"]?.asDouble ?? 0.5))
        case let .string(s):
            switch s {
            case "leading": return CGPoint(x: 0, y: 0.5)
            case "trailing": return CGPoint(x: 1, y: 0.5)
            case "top": return CGPoint(x: 0.5, y: 0)
            case "bottom": return CGPoint(x: 0.5, y: 1)
            case "topLeading": return CGPoint(x: 0, y: 0)
            case "topTrailing": return CGPoint(x: 1, y: 0)
            case "bottomLeading": return CGPoint(x: 0, y: 1)
            case "bottomTrailing": return CGPoint(x: 1, y: 1)
            default: return CGPoint(x: 0.5, y: 0.5)
            }
        default:
            return CGPoint(x: 0.5, y: 0.5)
        }
    }

    private static func number(_ v: Value?) -> CGFloat? { v?.asDouble.map { CGFloat($0) } }

    private static func field(_ v: Value, _ name: String) -> Value? {
        if case let .record(r) = v { return r[name] }
        return nil
    }
}
