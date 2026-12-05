import LoomPlatform
import Metal

public extension LoomCALayer {
    var loomContinuousCorners: Bool {
        get {
            if #available(macOS 10.15, *) { return cornerCurve == .continuous }
            return false
        }
        set {
            if #available(macOS 10.15, *) { cornerCurve = newValue ? .continuous : .circular }
        }
    }

    func loomCopyCornerCurve(from other: LoomCALayer) {
        if #available(macOS 10.15, *) { cornerCurve = other.cornerCurve }
    }
}

public extension LoomFont {
    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFont.Weight) -> LoomFont {
        if #available(macOS 10.15, *) { return monospacedSystemFont(ofSize: size, weight: weight) }
        return LoomFont(name: weight.rawValue >= LoomFont.Weight.semibold.rawValue ? "Menlo-Bold" : "Menlo-Regular", size: size) ?? userFixedPitchFont(ofSize: size) ?? systemFont(ofSize: size, weight: weight)
    }

    func loomRounded(size: CGFloat) -> LoomFont? {
        if #available(macOS 10.15, *), let descriptor = fontDescriptor.withDesign(.rounded) { return LoomFont(descriptor: descriptor, size: size) }
        return nil
    }
}

public extension NSColor {
    static var loomSeparator: NSColor {
        if #available(macOS 10.14, *) { return separatorColor }
        return gridColor
    }

    static var loomIndigo: NSColor {
        if #available(macOS 10.15, *) { return systemIndigo }
        return NSColor(srgbRed: 88 / 255, green: 86 / 255, blue: 214 / 255, alpha: 1)
    }

    static var loomAccent: NSColor {
        if #available(macOS 10.14, *) { return controlAccentColor }
        return selectedControlColor
    }
}

public extension MTLDevice {
    var loomUnifiedMemory: Bool {
        if #available(macOS 10.15, *) { return hasUnifiedMemory }
        return false
    }
}

public extension ProcessInfo {
    var loomLowPowerMode: Bool {
        if #available(macOS 12.0, *) { return isLowPowerModeEnabled }
        return false
    }
}
