import CLoomHost
import Foundation
import LoomCore

struct MaskStrip {
    static let steps = 12

    let area: Area
    let alpha: Double

    static func cut(_ mask: LoomMovingMask, _ area: Area, scale: Double, x: (Double) -> Double, place: (Double) -> Double) -> [MaskStrip] {
        guard !area.isEmpty else { return [] }
        let center = Double(mask.center), reach = Double(mask.reach)
        var edges = [area.left]
        for i in 0...2 * steps {
            let edge = (place(center + reach * (Double(i) / Double(steps) - 1)) * scale).rounded() / scale
            if edge > edges[edges.count - 1], edge < area.right { edges.append(edge) }
        }
        edges.append(area.right)
        return zip(edges, edges.dropFirst()).map { left, right in
            MaskStrip(area: Area(left: left, top: area.top, right: right, bottom: area.bottom), alpha: Double(mask.alpha(at: CGFloat(x((left + right) / 2)))))
        }
    }
}

extension Painter {
    func maskStrips(_ e: Element, _ c: Canvas, _ bounds: CGRect) -> [MaskStrip]? {
        guard c.t.isStraight else { return nil }
        let value = e.style.mask, shimmers = LoomMovingMask.isShimmer(value)
        let frame = shimmers && e.kind == .text ? bounds.insetBy(dx: -2, dy: -3) : bounds
        guard let mask = LoomMovingMask(value, width: frame.width, at: time) else { return nil }
        let origin = Double(frame.minX), t = c.t
        var area = t.area(frame)
        if !shimmers { (area.left, area.right) = (min(area.left, 0), max(area.right, Double(screen.width))) }
        return MaskStrip.cut(mask, area, scale: Double(max(1, scale)), x: { ($0 - t.tx) / t.a - origin }, place: { ($0 + origin) * t.a + t.tx })
    }
}

struct KeyframeMask {
    let rect: CGRect
    let radius: Double
    let inverted: Bool

    func draw(_ c: Canvas, visible: Area, _ body: (Canvas, Area) -> Void) {
        let area = c.t.area(rect)
        if rect.isEmpty || !area.touches(visible) {
            if inverted { body(c, visible) }
            return
        }
        if !inverted, radius == 0, c.t.isStraight {
            c.clipped(to: area) { body($0, visible.shared(area)) }
            return
        }
        let t = c.t, origin = t.apply(rect.origin)
        loom_reveal_begin()
        body(c, visible)
        if loom_reveal_end(Float(rect.width), Float(rect.height), Float(radius), inverted, Float(t.a), Float(t.b), Float(t.c), Float(t.d), Float(origin.x), Float(origin.y)) { return }
        if !inverted {
            c.clipping(rect, Radii(radius)) { body($0, visible.shared(area)) }
            return
        }
        for band in outside(area, visible: visible, radius: radius * t.magnitude) {
            c.clipped(to: band) { body($0, band) }
        }
    }

    private func outside(_ area: Area, visible: Area, radius: Double) -> [Area] {
        var bands: [Area] = []
        func add(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) {
            let band = Area(left: left, top: top, right: right, bottom: bottom).shared(visible)
            if !band.isEmpty { bands.append(band) }
        }
        func sides(_ top: Double, _ bottom: Double, _ inset: Double) {
            add(visible.left, top, area.left + inset, bottom)
            add(area.right - inset, top, visible.right, bottom)
        }
        add(visible.left, visible.top, visible.right, area.top)
        add(visible.left, area.bottom, visible.right, visible.bottom)
        let r = min(radius, area.width / 2, area.height / 2)
        sides(area.top + r, area.bottom - r, 0)
        if r > 0 {
            let count = min(16, ceil(r)), step = r / count
            for i in 0..<Int(count) {
                let a = Double(i) * step, b = a + step
                let y = r - (a + b) / 2
                let inset = r - sqrt(max(0, r * r - y * y))
                sides(area.top + a, area.top + b, inset)
                sides(area.bottom - b, area.bottom - a, inset)
            }
        }
        return bands
    }
}
