import LoomPlatform
#if canImport(Metal)
import Metal
#endif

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

#if canImport(AppKit) || canImport(UIKit)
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
#endif

#if canImport(Metal)
public extension MTLDevice {
    var loomUnifiedMemory: Bool {
        if #available(macOS 10.15, *) { return hasUnifiedMemory }
        return false
    }
}
#endif

public extension ProcessInfo {
    var loomLowPowerMode: Bool {
        #if canImport(Darwin)
        if #available(macOS 12.0, *) { return isLowPowerModeEnabled }
        #endif
        return false
    }
}
