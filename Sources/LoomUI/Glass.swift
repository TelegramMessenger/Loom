import Foundation
import LoomCore
import LoomGeometry

extension LoomGlassMetrics {
    static let templateSide: CGFloat = 64
    static let templateCacheLimit = 32
    static let poolLimit = 16
    static let hostedPoolLimit = 8
    static let hostedGlassAttach: CGFloat = 120
    static let hostedGlassKeep: CGFloat = 240
    static let hostedGlassStep: CGFloat = 40

    static func clampedRadius(_ radius: CGFloat, size: CGSize) -> CGFloat {
        max(0, min(radius, min(size.width, size.height) / 2))
    }

    static func roundedComponents(_ comps: [CGFloat]) -> [CGFloat] {
        comps.map { ($0 * 1000).rounded() / 1000 }
    }

    static func rgba(_ comps: [CGFloat]) -> [CGFloat] {
        comps.count == 2 ? [comps[0], comps[0], comps[0], comps[1]] : comps
    }
}

enum LoomGlassStyle {
    static func field(_ v: Value, _ names: String...) -> Value? {
        guard case let .record(r) = v else { return nil }
        for n in names { if let x = r[n] { return x } }
        return nil
    }

    static func isGlass(_ v: Value) -> Bool {
        field(v, "material")?.text == "glass"
    }

    static func radius(_ v: Value, fallback: CGFloat) -> CGFloat {
        guard case let .record(r) = v else { return fallback }
        for n in ["radius", "cornerRadius"] {
            if let x = r[n]?.asDouble { return CGFloat(x) }
        }
        return fallback
    }

    static func defaultRadius(styleRadius: CGFloat) -> CGFloat {
        styleRadius > 0 ? styleRadius : 16
    }

    static func appearance(_ v: Value) -> String? {
        switch field(v, "appearance")?.text {
        case "dark": return "dark"
        case "light": return "light"
        case "chrome": return "chrome"
        default: return nil
        }
    }

    static func resolvedDark(appearance: String?, themeDark: Bool, chromeDark: Bool) -> Bool {
        switch appearance {
        case "dark": return true
        case "light": return false
        case "chrome": return chromeDark
        default: return themeDark
        }
    }

    static func tintAlpha(_ v: Value, fallback: Double = 0.3) -> CGFloat {
        CGFloat(field(v, "tintAlpha")?.asDouble ?? fallback)
    }

    static func customTint(_ v: Value) -> Bool {
        field(v, "customTint")?.isTruthy == true
    }

    static func tintComponents(_ t: Value) -> [CGFloat]? {
        guard let list = t.asList, list.count == 3 || list.count == 4 else { return nil }
        return list.map { CGFloat(max(0, min(1, $0.asDouble ?? 0))) }
    }

    static func shadowEnabled(_ v: Value, fallback: Bool = true) -> Bool {
        if let shadow = field(v, "shadow"), shadow != .null { return shadow.isTruthy }
        return fallback
    }

    static func borderEnabled(_ v: Value, fallback: Bool = true) -> Bool {
        if let border = field(v, "border"), border != .null { return border.isTruthy }
        return fallback
    }

    static func forceBlur(_ v: Value) -> Bool {
        field(v, "forceBlur")?.isTruthy == true
    }

    static func reuseEnabled(_ v: Value) -> Bool {
        field(v, "reuse") != .bool(false)
    }

    static func clipEnabled(_ v: Value) -> Bool {
        field(v, "clip")?.isTruthy == true
    }

    static func poolKey(appearance: String?, forceBlur: Bool) -> String {
        (appearance ?? "") + (forceBlur ? "#blur" : "")
    }

    static func parks(frame: CGRect, visible: CGRect, mounted: Bool) -> Bool {
        let margin = mounted ? LoomGlassMetrics.hostedGlassKeep : LoomGlassMetrics.hostedGlassAttach
        return !frame.intersects(visible.insetBy(dx: -margin, dy: -margin))
    }

    static func shouldRecheck(last: CGRect?, visible: CGRect, travel: CGFloat) -> Bool {
        guard let last else { return true }
        return !(last.size == visible.size && travel < LoomGlassMetrics.hostedGlassStep && abs(last.minY - visible.minY) < LoomGlassMetrics.hostedGlassStep && abs(last.minX - visible.minX) < LoomGlassMetrics.hostedGlassStep)
    }

    static func heldSize(current: CGSize, next: CGSize) -> CGSize {
        CGSize(width: max(current.width, next.width), height: max(current.height, next.height))
    }

    static func shouldMorph(resized: Bool, previous: CGSize, animating: Bool) -> Bool {
        resized && previous != .zero && animating
    }
}
