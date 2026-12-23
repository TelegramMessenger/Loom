import Foundation
import LoomCore

struct BoxShadow {
    let plan: LoomShadowPlan
    let ink: Ink

    init?(_ plan: LoomShadowPlan?, _ palette: Palette, opacity: Double? = nil) {
        guard let plan else { return nil }
        self.plan = plan
        ink = palette.ink(plan.color, "black").faded(opacity ?? Double(plan.opacity))
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        if plan.usesPath { c.shadow(bounds, radii, dx: Double(plan.offset.width), dy: Double(plan.offset.height), blur: Double(plan.radius), ink) }
    }
}

enum BoxEdge {
    case line(Double, dash: [Double])
    case sides(Insets, clipped: Bool)

    init?(_ e: Element, _ shown: Moving? = nil) {
        let s = e.style
        if s.borderSides.fields != nil {
            self = .sides(shown?.sides ?? Painter.sides(s), clipped: s.clip)
            return
        }
        let width = shown?.border ?? Double(s.borderWidth)
        guard e.kind != .segments, width > 0, let dash = Painter.borderIntervals(LoomStrokeDash(s.dash)?.pattern ?? []) else { return nil }
        self = .line(width, dash: dash)
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ ink: Ink) {
        switch self {
        case let .line(width, dash): c.fill(bounds, radii, nil, border: width, borderInk: ink, dash: dash)
        case let .sides(sides, clipped):
            let top = min(bounds.height, sides.top), bottom = min(bounds.height - top, sides.bottom)
            let leading = min(bounds.width, sides.leading), trailing = min(bounds.width - leading, sides.trailing)
            let middle = bounds.height - top - bottom
            func paint(_ canvas: Canvas) {
                if top > 0 { canvas.fill(CGRect(x: 0, y: 0, width: bounds.width, height: top), ink) }
                if bottom > 0 { canvas.fill(CGRect(x: 0, y: bounds.height - bottom, width: bounds.width, height: bottom), ink) }
                guard middle > 0 else { return }
                if leading > 0 { canvas.fill(CGRect(x: 0, y: top, width: leading, height: middle), ink) }
                if trailing > 0 { canvas.fill(CGRect(x: bounds.width - trailing, y: top, width: trailing, height: middle), ink) }
            }
            if clipped, !radii.isZero { c.clipping(bounds, radii, paint) } else { paint(c) }
        }
    }
}

final class BoxLook {
    private let ink: Ink?
    private let shadow: BoxShadow?
    private let edge: BoxEdge?
    private let line: Ink
    private let colors: Value
    private var gradient: (size: CGSize, value: Gradient?)?

    init?(_ e: Element, _ ink: Ink?, _ shadow: BoxShadow?, _ palette: Palette) {
        let s = e.style
        #if os(Android)
        guard s.gradient == .null else { return nil }
        #else
        let type = s.gradient.fields?["type"]?.text
        guard type != "wallpaper", type != "shimmer" else { return nil }
        #endif
        self.ink = ink
        self.shadow = shadow
        edge = BoxEdge(e)
        line = palette.ink(s.borderColor, "separator")
        colors = s.gradient
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ palette: Palette) -> (() -> Void)? {
        shadow?.paint(c, bounds, radii)
        let gradient = gradient(bounds, palette)
        c.fill(bounds, radii, gradient == nil ? ink : nil, gradient: gradient)
        guard let edge else { return nil }
        return { [line] in edge.paint(c, bounds, radii, line) }
    }

    private func gradient(_ bounds: CGRect, _ palette: Palette) -> Gradient? {
        guard colors != .null else { return nil }
        if let gradient, gradient.size == bounds.size { return gradient.value }
        let made = Painter.gradient(colors, bounds, palette)
        gradient = (bounds.size, made)
        return made
    }
}
