import AppKit

public extension CALayer {
    var loomContinuousCorners: Bool {
        get {
            if #available(macOS 10.15, *) { return cornerCurve == .continuous }
            return false
        }
        set {
            if #available(macOS 10.15, *) { cornerCurve = newValue ? .continuous : .circular }
        }
    }

    package static let loomContinuousCornerExpansion: CGFloat = {
        if #available(macOS 10.15, *) { return CALayer.cornerCurveExpansionFactor(.continuous) }
        return 1
    }()

    func loomCopyCornerCurve(from other: CALayer) {
        if #available(macOS 10.15, *) { cornerCurve = other.cornerCurve }
    }
}

public extension CGColor {
    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> CGColor {
        if #available(macOS 10.15, *) { return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        if let space = CGColorSpace(name: CGColorSpace.sRGB), let color = CGColor(colorSpace: space, components: [red, green, blue, alpha]) {
            return color
        }
        return CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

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

extension CGColor {
    package var native: NSColor { NSColor(cgColor: self) ?? .clear }
}
