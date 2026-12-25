public enum LoomFocusedControlKey: Equatable {
    case activate
    case clear
    case adjust(Int)

    public static func canActivate(_ element: Element) -> Bool {
        ![.segments, .chart, .chartPreview, .chartLegend, .pieChart].contains(element.kind) && !(element.kind == .button && element.style.disabled)
    }

    public static func consumesWhenBusy(_ name: String) -> Bool { name == "left" || name == "right" }

    public static func action(for name: String, on element: Element) -> Self? {
        switch name {
        case "space", "return", "enter": return .activate
        case "escape": return .clear
        case "left", "right":
            guard element.kind == .slider || element.kind == .stepSlider else { return nil }
            let increases = (name == "right") != element.style.flipsForRightToLeft
            return .adjust(increases ? 1 : -1)
        case "up", "down":
            guard element.kind == .slider, element.style.vertical else { return nil }
            return .adjust(name == "up" ? 1 : -1)
        default: return nil
        }
    }
}
