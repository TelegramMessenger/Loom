import Foundation
import LoomCore

enum SeekBar {
    static func takes(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth != nil }

    static func isLinear(_ e: Element) -> Bool { takes(e) && e.style.linear != .null }

    static func hasKnob(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth == nil && e.style.knob != nil }

    static func usesControlWidth(_ e: Element) -> Bool { isLinear(e) && LoomLinearOptions(e.style.linear).scrubUsesControlWidth }

    static func isLive(_ e: Element) -> Bool { LoomLinearOptions(e.style.linear).live }

    static func geometry(_ e: Element) -> LoomLinearGeometry {
        var geometry = LoomLinearGeometry()
        geometry.options = LoomLinearOptions(e.style.linear)
        geometry.height = max(0, e.style.lineWidth ?? 0)
        geometry.insets = e.style.padding
        return geometry
    }
}
