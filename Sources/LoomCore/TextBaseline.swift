import Foundation
#if canImport(AppKit) && canImport(CoreText)
import AppKit
import CoreText

public enum LoomTextBaseline {
    private struct Key: Hashable {
        let name: String
        let size: CGFloat
        let lineHeight: CGFloat
        let spacing: CGFloat
    }

    private static let lock = NSLock()
    private static var lifts: [Key: CGFloat] = [:]

    public static func spacing(lineHeight: CGFloat) -> CGFloat {
        floor(lineHeight * 0.12)
    }

    public static func lineHeight(_ font: LoomFont) -> CGFloat {
        floor(CTFontGetAscent(font) + CTFontGetDescent(font))
    }

    public static func capHeight(_ font: LoomFont) -> CGFloat { CTFontGetCapHeight(font) }

    public static func first(_ font: LoomFont) -> CGFloat {
        let height = lineHeight(font)
        let gap = spacing(lineHeight: height)
        return height - gap * 2 + lift(font, lineHeight: height, spacing: gap)
    }

    public static func keepsSystemPlacement(_ font: LoomFont) -> Bool {
        font.fontName.hasPrefix(".") || CTFontGetSymbolicTraits(font).contains(.traitMonoSpace) || CTFontGetCapHeight(font) <= 0
    }

    public static func lift(_ font: LoomFont, lineHeight: CGFloat, spacing: CGFloat) -> CGFloat {
        if keepsSystemPlacement(font) { return 0 }
        let key = Key(name: font.fontName, size: font.pointSize, lineHeight: lineHeight, spacing: spacing)
        lock.lock()
        let known = lifts[key]
        lock.unlock()
        if let known { return known }
        let system = LoomFont.systemFont(ofSize: font.pointSize)
        let systemHeight = LoomTextBaseline.lineHeight(system)
        let systemSpacing = spacing == LoomTextBaseline.spacing(lineHeight: lineHeight) ? LoomTextBaseline.spacing(lineHeight: systemHeight) : spacing
        let systemCapCentre = systemHeight - systemSpacing * 2 - CTFontGetCapHeight(system) / 2 - (systemHeight + systemSpacing) / 2
        let baseline = ((lineHeight + spacing) / 2 + systemCapCentre + CTFontGetCapHeight(font) / 2).rounded()
        let value = baseline - (lineHeight - spacing * 2)
        lock.lock()
        if lifts.count > 256 { lifts.removeAll(keepingCapacity: true) }
        lifts[key] = value
        lock.unlock()
        return value
    }
}
#else
public enum LoomTextBaseline {
    public static func spacing(lineHeight: CGFloat) -> CGFloat { floor(lineHeight * 0.12) }
    public static func lineHeight(_ font: LoomFont) -> CGFloat { floor(font.ascender - font.descender) }
    public static func capHeight(_ font: LoomFont) -> CGFloat { font.capHeight }
    public static func lift(_ font: LoomFont, lineHeight: CGFloat, spacing: CGFloat) -> CGFloat { 0 }
}
#endif
