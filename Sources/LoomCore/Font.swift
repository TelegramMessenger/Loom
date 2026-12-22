#if canImport(AppKit)
import AppKit
import CoreText

public typealias LoomFont = CTFont

public struct LoomFontWeight: Hashable, Comparable {
    public let rawValue: CGFloat

    public init(rawValue: CGFloat) { self.rawValue = rawValue }

    public static let ultraLight = LoomFontWeight(rawValue: NSFont.Weight.ultraLight.rawValue)
    public static let thin = LoomFontWeight(rawValue: NSFont.Weight.thin.rawValue)
    public static let light = LoomFontWeight(rawValue: NSFont.Weight.light.rawValue)
    public static let regular = LoomFontWeight(rawValue: NSFont.Weight.regular.rawValue)
    public static let medium = LoomFontWeight(rawValue: NSFont.Weight.medium.rawValue)
    public static let semibold = LoomFontWeight(rawValue: NSFont.Weight.semibold.rawValue)
    public static let bold = LoomFontWeight(rawValue: NSFont.Weight.bold.rawValue)
    public static let heavy = LoomFontWeight(rawValue: NSFont.Weight.heavy.rawValue)
    public static let black = LoomFontWeight(rawValue: NSFont.Weight.black.rawValue)

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var native: NSFont.Weight { NSFont.Weight(rawValue) }
}

public extension LoomFont {
    static var systemFontSize: CGFloat { NSFont.systemFontSize }

    static func systemFont(ofSize size: CGFloat) -> LoomFont { NSFont.systemFont(ofSize: size) as LoomFont }
    static func systemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont { NSFont.systemFont(ofSize: size, weight: weight.native) as LoomFont }
    static func boldSystemFont(ofSize size: CGFloat) -> LoomFont { NSFont.boldSystemFont(ofSize: size) as LoomFont }
    static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight.native) as LoomFont
    }
    static func monospacedSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        if #available(macOS 10.15, *) { return NSFont.monospacedSystemFont(ofSize: size, weight: weight.native) as LoomFont }
        return monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
    static func named(_ name: String, size: CGFloat) -> LoomFont? { NSFont(name: name, size: size).map { $0 as LoomFont } }
    static func register(_ file: URL) { CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil) }
    static func attribute(_ value: Any?) -> LoomFont? { (value as? NSFont).map { $0 as LoomFont } }

    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        if #available(macOS 10.15, *) { return NSFont.monospacedSystemFont(ofSize: size, weight: weight.native) as LoomFont }
        return named(weight >= .semibold ? "Menlo-Bold" : "Menlo-Regular", size: size)
            ?? fixedPitch(ofSize: size) ?? systemFont(ofSize: size, weight: weight)
    }
    static func fixedPitch(ofSize size: CGFloat) -> LoomFont? { NSFont.userFixedPitchFont(ofSize: size).map { $0 as LoomFont } }

    var pointSize: CGFloat { native.pointSize }
    var fontName: String { native.fontName }
    var familyName: String? { native.familyName }
    var ascender: CGFloat { native.ascender }
    var descender: CGFloat { native.descender }
    var leading: CGFloat { native.leading }
    var capHeight: CGFloat { native.capHeight }
    var xHeight: CGFloat { native.xHeight }
    var underlinePosition: CGFloat { native.underlinePosition }
    var underlineThickness: CGFloat { native.underlineThickness }

    var isBold: Bool { CTFontGetSymbolicTraits(self).contains(.traitBold) }
    var isItalic: Bool { CTFontGetSymbolicTraits(self).contains(.traitItalic) }
    var isMonospaced: Bool { CTFontGetSymbolicTraits(self).contains(.traitMonoSpace) }

    internal static var hasNativeBaselineReference: Bool { true }
    internal var baselineLineHeight: CGFloat { floor(CTFontGetAscent(self) + CTFontGetDescent(self)) }
    internal var baselineCapHeight: CGFloat { CTFontGetCapHeight(self) }
    internal var baselineReferenceFont: LoomFont? { LoomFont.systemFont(ofSize: pointSize) }
    var weight: LoomFontWeight { LoomFontWeight(rawValue: (CTFontCopyTraits(self) as? [CFString: Any])?[kCTFontWeightTrait] as? CGFloat ?? 0) }

    func italicized() -> LoomFont {
        let descriptor = native.fontDescriptor
        return with(descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)), size: pointSize)
    }

    func designed(_ design: String, size: CGFloat) -> LoomFont {
        guard #available(macOS 10.15, *) else { return self }
        let system: NSFontDescriptor.SystemDesign
        switch design {
        case "rounded": system = .rounded
        case "serif": system = .serif
        default: system = .monospaced
        }
        return native.fontDescriptor.withDesign(system).map { with($0, size: size) } ?? self
    }

    func featured(_ features: String, size: CGFloat) -> LoomFont {
        let settings: [[NSFontDescriptor.FeatureKey: Any]] = features.split(separator: ",").map {
            [NSFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureTag as String): String($0), NSFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureValue as String): 1]
        }
        return with(native.fontDescriptor.addingAttributes([.featureSettings: settings]), size: size)
    }

    func resized(_ size: CGFloat) -> LoomFont { with(native.fontDescriptor, size: size) }

    func loomRounded(size: CGFloat) -> LoomFont? {
        if #available(macOS 10.15, *), let descriptor = native.fontDescriptor.withDesign(.rounded) { return NSFont(descriptor: descriptor, size: size).map { $0 as LoomFont } }
        return nil
    }

    var native: NSFont { self as NSFont }
    func with(_ descriptor: NSFontDescriptor, size: CGFloat) -> LoomFont { NSFont(descriptor: descriptor, size: size).map { $0 as LoomFont } ?? self }
}

extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = {
        guard #available(macOS 11.0, *) else { return nil }
        return LoomSymbolCache { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    }()
}
#else
import Foundation

extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = nil
}

public struct LoomFontWeight: Hashable, Comparable {
    public let rawValue: CGFloat

    public init(rawValue: CGFloat) { self.rawValue = rawValue }

    public static let ultraLight = LoomFontWeight(rawValue: -0.8)
    public static let thin = LoomFontWeight(rawValue: -0.6)
    public static let light = LoomFontWeight(rawValue: -0.4)
    public static let regular = LoomFontWeight(rawValue: 0)
    public static let medium = LoomFontWeight(rawValue: 0.23)
    public static let semibold = LoomFontWeight(rawValue: 0.3)
    public static let bold = LoomFontWeight(rawValue: 0.4)
    public static let heavy = LoomFontWeight(rawValue: 0.56)
    public static let black = LoomFontWeight(rawValue: 0.62)

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public final class LoomFont: Hashable {
    public let fontName: String
    public let pointSize: CGFloat
    public let ascender: CGFloat
    public let descender: CGFloat
    public let leading: CGFloat
    public let capHeight: CGFloat
    public let xHeight: CGFloat
    public let weight: LoomFontWeight
    public let italic: Bool
    public let monospaced: Bool
    public let digits: Bool
    public let features: String?

    public convenience init(name: String, size: CGFloat, ascender: CGFloat, descender: CGFloat, leading: CGFloat = 0, capHeight: CGFloat) {
        self.init(name: name, size: size, ascender: ascender, descender: descender, leading: leading, capHeight: capHeight, isMonospaced: false)
    }

    public init(name: String, size: CGFloat, ascender: CGFloat, descender: CGFloat, leading: CGFloat = 0, capHeight: CGFloat, isMonospaced: Bool) {
        fontName = name
        pointSize = size
        self.ascender = ascender
        self.descender = descender
        self.leading = leading
        self.capHeight = capHeight
        xHeight = capHeight * 0.7
        weight = .regular
        italic = false
        monospaced = isMonospaced
        digits = false
        features = nil
    }

    public init(pointSize: CGFloat, weight: LoomFontWeight = .regular, italic: Bool = false, monospaced: Bool = false, digits: Bool = false, fontName: String = "system", features: String? = nil) {
        self.pointSize = pointSize
        self.weight = weight
        self.italic = italic
        self.monospaced = monospaced
        self.digits = digits
        self.fontName = fontName
        self.features = features
        ascender = pointSize * 0.95
        descender = -pointSize * 0.25
        leading = 0
        capHeight = pointSize * 0.7
        xHeight = pointSize * 0.5
    }

    public static var systemFontSize: CGFloat { 13 }

    public static func systemFont(ofSize size: CGFloat) -> LoomFont { LoomFont(pointSize: size) }
    public static func systemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont { LoomFont(pointSize: size, weight: weight) }
    public static func boldSystemFont(ofSize size: CGFloat) -> LoomFont { LoomFont(pointSize: size, weight: .bold) }
    public static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, digits: true)
    }
    public static func monospacedSystemFont(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, monospaced: true)
    }
    public static func named(_ name: String, size: CGFloat) -> LoomFont? { LoomFont(pointSize: size, fontName: name) }
    public static func loomMonospaced(ofSize size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, monospaced: true, fontName: weight >= .semibold ? "Menlo-Bold" : "Menlo-Regular")
    }

    public var familyName: String? { fontName }
    public var isBold: Bool { weight >= .semibold }
    public var isItalic: Bool { italic }
    public var isMonospaced: Bool { monospaced }

    public func italicized() -> LoomFont {
        LoomFont(pointSize: pointSize, weight: weight, italic: true, monospaced: monospaced, digits: digits, fontName: fontName, features: features)
    }

    public func designed(_ design: String, size: CGFloat) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, italic: italic, monospaced: design == "monospaced" || monospaced, digits: digits, fontName: design, features: features)
    }

    public func featured(_ features: String, size: CGFloat) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, italic: italic, monospaced: monospaced, digits: digits || features.contains("tnum"), fontName: fontName, features: features)
    }

    public func resized(_ size: CGFloat) -> LoomFont {
        LoomFont(pointSize: size, weight: weight, italic: italic, monospaced: monospaced, digits: digits, fontName: fontName, features: features)
    }

    public func loomRounded(size: CGFloat) -> LoomFont? {
        LoomFont(pointSize: size, weight: weight, italic: italic, monospaced: monospaced, digits: digits, fontName: "rounded", features: features)
    }

    static var hasNativeBaselineReference: Bool { false }
    var baselineLineHeight: CGFloat { floor(ascender - descender) }
    var baselineCapHeight: CGFloat { capHeight }
    var baselineReferenceFont: LoomFont? { nil }

    public static func == (lhs: LoomFont, rhs: LoomFont) -> Bool {
        lhs.fontName == rhs.fontName && lhs.pointSize == rhs.pointSize && lhs.ascender == rhs.ascender && lhs.descender == rhs.descender
            && lhs.leading == rhs.leading && lhs.capHeight == rhs.capHeight && lhs.weight == rhs.weight && lhs.italic == rhs.italic
            && lhs.monospaced == rhs.monospaced && lhs.digits == rhs.digits && lhs.features == rhs.features
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fontName)
        hasher.combine(pointSize)
        hasher.combine(weight)
        hasher.combine(italic)
        hasher.combine(monospaced)
        hasher.combine(digits)
        hasher.combine(features)
    }
}
#endif
