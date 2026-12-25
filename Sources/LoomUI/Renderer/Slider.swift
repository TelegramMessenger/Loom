import Foundation
import LoomCore

typealias VerticalSlider = LoomVerticalSlider

enum SliderBar {
    static func fraction(_ e: Element) -> CGFloat {
        LoomSliderLayout.fraction(of: e.style.value, from: e.style.minValue, to: e.style.maxValue)
    }

    static func fraction(_ e: Element, atY y: CGFloat, scale: CGFloat) -> CGFloat {
        VerticalSlider(size: e.frame.size, padding: e.style.padding).fraction(atY: y, fallbackHeight: e.frame.height)
    }
}

extension Painter {
    func slider(_ e: Element, _ canvas: Canvas, _ rect: CGRect) {
        let c = canvas.moved(Double(rect.minX), Double(rect.minY), opacity: 1), size = rect.size
        let s = e.style, device = CGFloat(max(1, scale))
        let fraction = scrub.flatMap { $0.element === e ? CGFloat($0.fraction) : nil } ?? SliderBar.fraction(e)
        if s.vertical {
            let bar = VerticalSlider(size: size, padding: s.padding).layout(fraction: fraction, lineWidth: s.lineWidth, scale: device)
            let radii = Radii(Double(bar.track.width) / 2), radius = Double(bar.knob.width) / 2
            c.fill(bar.track, radii, palette.ink(s.background, "track"))
            c.fill(bar.fill, radii, palette.ink(s.tint, "accent"))
            c.shadow(bar.knob, radius: radius, dx: 0, dy: 2, blur: 5, Ink(0, 0, 0, 0.3))
            c.fill(bar.knob, Radii(radius), palette.ink(s.foreground, "card"), border: 2, borderInk: palette.ink(fraction == 0 ? s.offTint ?? s.borderColor : s.borderColor, "accent"))
            return
        }
        track(e, c, size, device)
    }

    private func track(_ e: Element, _ c: Canvas, _ size: CGSize, _ device: CGFloat) {
        let s = e.style, isFlat = s.lineWidth != nil, isSmall = !isFlat && s.knob != nil
        let origin = s.origin.map { LoomSliderLayout.fraction(of: $0, from: s.minValue, to: s.maxValue) }
        let layout = LoomSliderLayout(LoomSliderLayout.Form(s), in: size, fraction: SliderBar.fraction(e), origin: origin, scale: device)
        let radii = isSmall ? Radii() : Radii(Double(layout.track.height) / 2), ink = palette.ink(isFlat ? s.tint : s.tint ?? s.foreground, "accent")
        c.fill(layout.track, radii, palette.ink(s.background, "track"))
        if isFlat {
            c.clipping(layout.track, radii) { $0.fill(layout.fill, radii, ink) }
        } else {
            c.fill(layout.fill, radii.clamped(layout.fill.size), ink)
        }
        if let tick = layout.tick { c.fill(tick, ink) }
        guard let knob = layout.knob else { return }
        let radius = Double(knob.width) / 2
        if isFlat {
            c.fill(knob, Radii(radius), palette.ink(s.borderColor, "separator"))
            c.fill(knob.insetBy(dx: 1, dy: 1), Radii(radius - 1), palette.ink(s.foreground, "card"))
        } else {
            c.shadow(knob, radius: radius, dx: 0, dy: isSmall ? 0.5 : 1, blur: isSmall ? 0.75 : 2, Ink(0, 0, 0, isSmall ? 0.5 : 0.25))
            c.fill(knob, Radii(radius), Ink(1, 1, 1))
        }
    }
}
