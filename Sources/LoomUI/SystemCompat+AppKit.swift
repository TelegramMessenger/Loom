#if os(macOS)
import LoomPlatform

public extension NSAppearance {
    static func loom(dark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) { return NSAppearance(named: dark ? .darkAqua : .aqua) }
        return NSAppearance(named: dark ? .vibrantDark : .aqua)
    }

    var loomIsDark: Bool {
        if #available(macOS 10.14, *) { return bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        return name == .vibrantDark
    }
}

public extension LoomFont {
    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFont.Weight) -> LoomFont {
        if #available(macOS 10.15, *) { return monospacedSystemFont(ofSize: size, weight: weight) }
        return LoomFont(name: weight.rawValue >= LoomFont.Weight.semibold.rawValue ? "Menlo-Bold" : "Menlo-Regular", size: size) ?? userFixedPitchFont(ofSize: size) ?? systemFont(ofSize: size, weight: weight)
    }
}

public extension LoomColor {
    static var loomSeparator: LoomColor {
        if #available(macOS 10.14, *) { return separatorColor }
        return gridColor
    }

    static var loomIndigo: LoomColor {
        if #available(macOS 10.15, *) { return systemIndigo }
        return LoomColor(srgbRed: 88 / 255, green: 86 / 255, blue: 214 / 255, alpha: 1)
    }

    static var loomAccent: LoomColor {
        if #available(macOS 10.14, *) { return controlAccentColor }
        return selectedControlColor
    }
}

public extension NSScreen {
    var loomMaximumFramesPerSecond: Int {
        if #available(macOS 12.0, *) { return maximumFramesPerSecond }
        return 60
    }
}
#endif
