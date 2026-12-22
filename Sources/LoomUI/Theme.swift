import Foundation
import LoomCore
import LoomGeometry

public enum LoomWallpaperMode: Equatable {
    case color(LoomColor)
    case gradient([LoomColor], rotation: CGFloat)
    case pattern(LoomPixelImage, size: CGSize, colors: [LoomColor], intensity: CGFloat, rotation: CGFloat)

    public static func == (a: LoomWallpaperMode, b: LoomWallpaperMode) -> Bool {
        switch (a, b) {
        case let (.color(x), .color(y)): return x == y
        case let (.gradient(x, r1), .gradient(y, r2)): return x == y && r1 == r2
        case let (.pattern(i1, s1, c1, n1, r1), .pattern(i2, s2, c2, n2, r2)): return i1 === i2 && s1 == s2 && c1 == c2 && n1 == n2 && r1 == r2
        default: return false
        }
    }
}

extension LoomColorFilter {
    public func apply(_ color: LoomColor) -> LoomColor {
        guard !isIdentity, let c = LoomTheme.srgbComponents(color) else { return color }
        let rgb = matrix.map { row in min(1, max(0, row[0] * c[0] + row[1] * c[1] + row[2] * c[2])) }
        return LoomTheme.srgb(CGFloat(rgb[0]), CGFloat(rgb[1]), CGFloat(rgb[2]), CGFloat(c[3]))
    }
}

public typealias FontSize = CGFloat

public extension FontSize {
    static let small: CGFloat = 11.0
    static let short: CGFloat = 12.0
    static let text: CGFloat = 13.0
    static let title: CGFloat = 14.0
    static let header: CGFloat = 15.0
    static let huge: CGFloat = 18.0
}

public extension LoomFont {
    static func themed(_ size: FontSize, weight: LoomFontWeight, italic: Bool = false) -> LoomFont { LoomFontFamily.current.font(size, weight: weight, italic: italic) }
    static func normal(_ size: FontSize) -> LoomFont { LoomFontFamily.current.normal(size) }
    static func normalMonospaced(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular) }
    static func light(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .light) }
    static func italic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .regular, italic: true) }
    static func boldItalic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .medium, italic: true) }
    static func italicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular, italic: true) }
    static func semiboldItalicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold, italic: true) }
    static func semiboldMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold) }
    static func avatar(_ size: FontSize) -> LoomFont {
        LoomThemePlatform.avatar(size)
    }
    static func digits(_ size: FontSize, weight: LoomFontWeight = .regular) -> LoomFont { LoomFontFamily.current.digits(size, weight: weight) }
    static func serif(_ size: FontSize, weight: LoomFontWeight = .regular, italic: Bool = false) -> LoomFont {
        LoomFontFamily.serif.font(size, weight: weight, italic: italic)
    }
    static func medium(_ size: FontSize) -> LoomFont { LoomFontFamily.current.medium(size) }
    static func semibold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func bold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func code(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .medium) }
}

public struct LoomFontFamily: Hashable {
    public let id: String
    private let text: (CGFloat, LoomFontWeight, Bool) -> LoomFont
    private let tabular: ((CGFloat, LoomFontWeight) -> LoomFont)?

    public init(id: String, font: @escaping (_ size: CGFloat, _ weight: LoomFontWeight, _ italic: Bool) -> LoomFont,
                digits: ((_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont)? = nil) {
        self.id = id
        self.text = font
        self.tabular = digits
    }

    public static let system = LoomFontFamily(id: "system", font: { size, weight, italic in
        styled(.systemFont(ofSize: size, weight: weight), italic: italic)
    }, digits: { .monospacedDigitSystemFont(ofSize: $0, weight: $1) })

    public static let rounded = designed("rounded")
    public static let serif = designed("serif")
    public static let monospaced = designed("monospaced")

    private static func designed(_ design: String) -> Self {
        Self(id: design, font: { size, weight, italic in
            LoomThemePlatform.designed(design, size: size, weight: weight, italic: italic)
        })
    }

    static func styled(_ font: LoomFont, italic: Bool) -> LoomFont {
        italic ? font.italicized() : font
    }

    public init(id: String, postScriptName: String, styles: [(LoomFontWeight, String)]) {
        self.init(id: id, font: { size, weight, italic in
            let face = styles.last(where: { $0.0 <= weight })?.1 ?? "Regular"
            let suffix = italic ? (face == "Regular" ? "" : face) + "Italic" : face
            let name = suffix.isEmpty ? postScriptName : postScriptName + "-" + suffix
            return LoomFont.named(name, size: size) ?? Self.system.font(size, weight: weight, italic: italic)
        })
    }

    public func font(_ size: CGFloat, weight: LoomFontWeight, italic: Bool = false) -> LoomFont {
        text(size, weight, italic)
    }

    public func normal(_ size: CGFloat) -> LoomFont { font(size, weight: .regular) }
    public func medium(_ size: CGFloat) -> LoomFont { font(size, weight: .medium) }
    public func bold(_ size: CGFloat) -> LoomFont { font(size, weight: .semibold) }

    private static let currentLock = NSLock()
    private static var storedCurrent = LoomFontFamily.system

    public static var current: LoomFontFamily {
        get {
            currentLock.lock()
            defer { currentLock.unlock() }
            return storedCurrent
        }
        set {
            currentLock.lock()
            storedCurrent = newValue
            currentLock.unlock()
        }
    }

    public func digits(_ size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        tabular?(size, weight) ?? text(size, weight, false).featured("tnum", size: size)
    }

    public static func == (lhs: LoomFontFamily, rhs: LoomFontFamily) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct LoomTheme {
    public var colors: [String: LoomColor] {
        didSet { refreshIdentity() }
    }
    public var fontSizes: [String: (CGFloat, String)] {
        didSet { refreshIdentity() }
    }
    public var nativeFonts: [String: LoomFont] = [:] {
        didSet { refreshIdentity() }
    }
    public var fontFamily: LoomFontFamily? {
        didSet { refreshIdentity() }
    }
    public var isDark: Bool {
        didSet { refreshIdentity() }
    }
    public var colorFilter: LoomColorFilter? {
        didSet {
            if colorFilter?.isIdentity == true { colorFilter = nil }
            refreshIdentity()
        }
    }
    public private(set) var identity: Int
    private var holdsIdentity = false
    public var symbolsOnly = false
    public var images: ((String) -> LoomPixelImage?)?
    var contextImages: [String: LoomPixelImage]?
    public var icons: LoomIconSet?
    public var imageScale: CGFloat? = nil
    #if canImport(AppKit)
    public var compactSegmentStyle: LoomCompactSegmentStyle?
    #endif
    public var prefetchImages: (([String]) -> Void)?
    public var wallpaper: LoomWallpaperMode?
    public var wallpaperPhase = 0
    public var wallpaperProvider: (() -> (mode: LoomWallpaperMode?, phase: Int))?
    #if canImport(AppKit)
    public var hostTextContentFilter: LoomHostTextContentFilter?
    #endif

    public init(colors: [String: LoomColor], fontSizes: [String: (CGFloat, String)]? = nil, isDark: Bool, images: ((String) -> LoomPixelImage?)? = nil) {
        self.colors = colors
        self.fontSizes = fontSizes ?? LoomTheme.baseFonts
        self.isDark = isDark
        self.images = images
        self.identity = LoomTheme.identity(colors, self.fontSizes, [:], isDark, nil, nil)
    }

    private mutating func refreshIdentity() {
        guard !holdsIdentity else { return }
        identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark, colorFilter, fontFamily)
    }

    mutating func restyle(colors: [String: LoomColor], fontSizes: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], identity: Int) {
        holdsIdentity = true
        self.colors = colors
        self.fontSizes = fontSizes
        self.nativeFonts = nativeFonts
        holdsIdentity = false
        self.identity = identity
    }

    static func identity(_ colors: [String: LoomColor], _ fonts: [String: (CGFloat, String)], _ nativeFonts: [String: LoomFont], _ dark: Bool, _ filter: LoomColorFilter?, _ family: LoomFontFamily?) -> Int {
        var colorHash = 0
        for (k, c) in colors {
            var h = Hasher()
            h.combine(k)
            h.combine(c.numberOfComponents)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in fonts {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(nativeFonts)
        h.combine(dark)
        h.combine(filter)
        h.combine(family)
        return h.finalize()
    }

    public func samePalette(_ other: LoomTheme) -> Bool {
        identity == other.identity && colorFilter == other.colorFilter && symbolsOnly == other.symbolsOnly && isDark == other.isDark && imageScale == other.imageScale && icons === other.icons
            && colors == other.colors && sameFonts(other) && sameHostStyle(other)
    }

    func resolvedImageScale(fallback: CGFloat) -> CGFloat {
        max(1, imageScale ?? fallback)
    }

    func sameHostStyle(_ other: LoomTheme) -> Bool {
        #if canImport(AppKit)
        return compactSegmentStyle == other.compactSegmentStyle
        #else
        return true
        #endif
    }

    public func sameFonts(_ other: LoomTheme) -> Bool {
        nativeFonts == other.nativeFonts && fontFamily == other.fontFamily && fontSizes.count == other.fontSizes.count && fontSizes.allSatisfy { k, v in other.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }
    }

    public static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> LoomColor {
        srgb(CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, alpha)
    }

    static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> LoomColor {
        LoomThemePlatform.srgb(r, g, b, a)
    }

    static let baseFonts: [String: (CGFloat, String)] = [
        "largeTitle": (26, "bold"), "title": (20, "semibold"), "title2": (17, "semibold"), "headline": (15, "semibold"),
        "body": (13, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"), "caption": (11, "regular"), "footnote": (10, "regular"),
    ]

    public static let light = LoomTheme(colors: [
        "text": rgb(0x000000), "secondary": rgb(0x8e8e93), "muted": rgb(0x6e6e73), "accent": rgb(0x2481cc), "accentText": rgb(0xffffff),
        "background": rgb(0xffffff), "groupedBackground": rgb(0xf4f4f5), "surface": rgb(0xf4f4f5), "card": rgb(0xffffff), "separator": rgb(0xe3e3e8),
        "red": rgb(0xff3b30), "green": rgb(0x34c759), "orange": rgb(0xff9500), "blue": rgb(0x007aff), "yellow": rgb(0xffcc00),
        "purple": rgb(0xaf52de), "pink": rgb(0xff2d55), "gray": rgb(0x8e8e93), "teal": rgb(0x30b0c7), "indigo": rgb(0x5856d6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0xe5e5ea), "overlay": rgb(0x000000, 0.4),
    ].merging(systemColors(dark: false)) { $1 }, fontSizes: baseFonts, isDark: false)

    public static let dark = LoomTheme(colors: [
        "text": rgb(0xffffff), "secondary": rgb(0x8e8e93), "muted": rgb(0x98989d), "accent": rgb(0x3e88f7), "accentText": rgb(0xffffff),
        "background": rgb(0x1c1c1e), "groupedBackground": rgb(0x1c1c1e), "surface": rgb(0x2c2c2e), "card": rgb(0x242426), "separator": rgb(0x3a3a3c),
        "red": rgb(0xff453a), "green": rgb(0x30d158), "orange": rgb(0xff9f0a), "blue": rgb(0x0a84ff), "yellow": rgb(0xffd60a),
        "purple": rgb(0xbf5af2), "pink": rgb(0xff375f), "gray": rgb(0x8e8e93), "teal": rgb(0x40c8e0), "indigo": rgb(0x5e5ce6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0x3a3a3c), "overlay": rgb(0x000000, 0.6),
    ].merging(systemColors(dark: true)) { $1 }, fontSizes: baseFonts, isDark: true)

    public static func systemColors(dark: Bool) -> [String: LoomColor] {
        LoomThemePlatform.systemColors(dark: dark)
    }

    public func color(_ ref: ColorRef?, default d: String) -> LoomColor {
        guard let ref = ref else { return colors[d] ?? LoomTheme.rgb(0) }
        return resolve(ref) ?? colors[d] ?? LoomTheme.rgb(0)
    }

    public func colorOrNil(_ ref: ColorRef?) -> LoomColor? {
        guard let ref = ref else { return nil }
        return resolve(ref)
    }

    func resolve(_ ref: ColorRef) -> LoomColor? {
        switch ref {
        case let .token(t): return colors[t] ?? shade(t)
        case let .rgba(v):
            let literal = LoomTheme.rgb(v >> 8, CGFloat(v & 0xff) / 255)
            return colorFilter?.apply(literal) ?? literal
        case let .themed(light, dark): return resolve(isDark ? dark : light)
        case let .alpha(base, o):
            guard let c = resolve(base) else { return nil }
            return c.copy(alpha: c.alpha * CGFloat(o)) ?? c
        case let .fixed(base, o):
            guard let c = resolve(base) else { return nil }
            return c.copy(alpha: CGFloat(o)) ?? c
        case let .shade(base, k):
            guard let c = resolve(base) else { return nil }
            return LoomTheme.shaded(c, CGFloat(k))
        case let .mix(a, b, t):
            guard let x = resolve(a).flatMap(LoomTheme.srgbComponents), let y = resolve(b).flatMap(LoomTheme.srgbComponents) else { return nil }
            let c = ColorRef.mixedComponents(x, y, t).map { CGFloat($0) }
            return LoomTheme.srgb(c[0], c[1], c[2], c[3])
        case let .mixColors(from, to, fraction):
            guard let a = resolve(from), let b = resolve(to) else { return nil }
            return LoomTheme.mixed(a, b, CGFloat(fraction))
        case let .mixHSB(from, to, fraction):
            guard let a = resolve(from).flatMap(LoomTheme.srgbComponents), let b = resolve(to).flatMap(LoomTheme.srgbComponents) else { return nil }
            return LoomTheme.mixedHSB(a, b, fraction)
        }
    }

    static func hsb(_ c: [Double]) -> [Double] {
        let high = Swift.max(c[0], c[1], c[2]), low = Swift.min(c[0], c[1], c[2]), delta = high - low
        guard delta > 0 else { return [0, 0, high] }
        var hue: Double
        if high == c[0] {
            hue = (c[1] - c[2]) / delta
        } else if high == c[1] {
            hue = (c[2] - c[0]) / delta + 2
        } else {
            hue = (c[0] - c[1]) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return [hue, delta / high, high]
    }

    static func rgb(hue: Double, saturation s: Double, brightness v: Double) -> [Double] {
        let h = (hue - hue.rounded(.down)) * 6
        let sector = Int(h) % 6, f = h - h.rounded(.down)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch sector {
        case 0: return [v, t, p]
        case 1: return [q, v, p]
        case 2: return [p, v, t]
        case 3: return [p, q, v]
        case 4: return [t, p, v]
        default: return [v, p, q]
        }
    }

    static func mixedHSB(_ from: [Double], _ to: [Double], _ fraction: Double) -> LoomColor? {
        LoomThemePlatform.mixedHSB(from, to, fraction)
    }

    static func srgbComponents(_ c: LoomColor) -> [Double]? {
        LoomThemePlatform.srgbComponents(c)
    }

    static func shaded(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        let key = LoomTheme.ShadeKey(color: c, amount: amount)
        if let cached = LoomTheme.shades[key] { return cached }
        let made = LoomTheme.brightness(c, amount)
        if LoomTheme.shades.count > 64 { LoomTheme.shades.removeAll() }
        LoomTheme.shades[key] = made
        return made
    }

    struct MixKey: Hashable {
        let from: LoomColor
        let to: LoomColor
        let fraction: CGFloat
    }

    static var mixes: [MixKey: LoomColor] = [:]

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        LoomThemePlatform.mixed(from, to, fraction)
    }

    func shade(_ token: String) -> LoomColor? {
        let amount: CGFloat
        let base: Substring
        if token.hasSuffix(".darker") {
            amount = 0.85
            base = token.dropLast(7)
        } else if token.hasSuffix(".lighter") {
            amount = 1.15
            base = token.dropLast(8)
        } else {
            return nil
        }
        guard let c = colors[String(base)] else { return nil }
        return LoomTheme.shaded(c, amount)
    }

    struct ShadeKey: Hashable {
        let color: LoomColor
        let amount: CGFloat
    }

    static var shades: [ShadeKey: LoomColor] = [:]

    static func brightness(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        LoomThemePlatform.brightness(c, amount)
    }

    static func weight(_ name: String) -> LoomFontWeight {
        switch name {
        case "ultraLight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .regular
        }
    }

    public mutating func setNativeRichTruncationInk(_ ink: LoomColor, for style: String) {
        colors[Self.nativeRichTruncationKey(style)] = ink
    }

    func nativeRichTruncationInk(_ style: String) -> ColorRef? {
        let key = Self.nativeRichTruncationKey(style)
        return colors[key].map { _ in .token(key) }
    }

    private static func nativeRichTruncationKey(_ style: String) -> String {
        "nativeRichTruncation." + style
    }

    func nativeFont(_ spec: FontSpec) -> LoomFont? {
        guard let style = spec.style, spec.digits != true, spec.monospaced != true, spec.designName == nil, spec.featureSet == 0 else { return nil }
        let variant = spec.weight.flatMap { nativeFonts["\(style).\($0)"] }
        if let variant, spec.size.map({ $0 == variant.pointSize }) ?? true { return variant }
        guard let font = nativeFonts[style], spec.size.map({ $0 == font.pointSize }) ?? true else { return nil }
        return font
    }

    public func font(_ spec: FontSpec) -> LoomFont {
        if let nativeFont = nativeFont(spec) { return nativeFont }
        let base = fontSizes[spec.style ?? "body"] ?? fontSizes["body"]!
        let size = max(1, min(200, spec.size ?? base.0))
        let weight = LoomTheme.weight(spec.weight ?? base.1)
        let font: LoomFont
        if spec.digits == true {
            font = fontFamily?.digits(size, weight: weight) ?? LoomFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        } else if spec.monospaced == true {
            font = LoomFont.monospacedSystemFont(ofSize: size, weight: weight)
        } else if spec.designName == "app" {
            font = LoomThemePlatform.hostFont(size: size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        } else {
            font = fontFamily?.font(size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        }
        let designed = spec.designName.flatMap { $0 == "app" ? nil : font.designed($0, size: size) } ?? font
        guard let features = spec.features else { return designed }
        return designed.featured(features, size: size)
    }
}

public final class LoomThemeStyle {
    private struct Applied {
        let baseIdentity: Int
        let baseColors: [String: LoomColor]
        let baseFontSizes: [String: (CGFloat, String)]
        let baseNativeFonts: [String: LoomFont]
        let isDark: Bool
        let colorFilter: LoomColorFilter?
        let fontFamily: LoomFontFamily?
        let colors: [String: LoomColor]
        let fontSizes: [String: (CGFloat, String)]
        let nativeFonts: [String: LoomFont]
        let identity: Int

        func matches(_ theme: LoomTheme) -> Bool {
            baseIdentity == theme.identity && isDark == theme.isDark && colorFilter == theme.colorFilter && fontFamily == theme.fontFamily && baseColors == theme.colors &&
                baseNativeFonts == theme.nativeFonts && baseFontSizes.count == theme.fontSizes.count &&
                baseFontSizes.allSatisfy { key, value in theme.fontSizes[key].map { $0.0 == value.0 && $0.1 == value.1 } ?? false }
        }
    }

    public let colors: [String: LoomColor]
    public let fontSizes: [String: CGFloat]
    private let lock = NSLock()
    private var applied: Applied?
    private var computeCount = 0

    public init(colors: [String: LoomColor] = [:], fontSizes: [String: CGFloat] = [:]) {
        self.colors = colors
        self.fontSizes = fontSizes
    }

    public var isEmpty: Bool { colors.isEmpty && fontSizes.isEmpty }

    var computations: Int {
        lock.lock()
        defer { lock.unlock() }
        return computeCount
    }

    public func apply(to theme: inout LoomTheme) {
        guard !isEmpty else { return }
        lock.lock()
        let known = applied
        lock.unlock()
        if let known, known.matches(theme) {
            theme.restyle(colors: known.colors, fontSizes: known.fontSizes, nativeFonts: known.nativeFonts, identity: known.identity)
            return
        }
        var colors = theme.colors
        for (key, color) in self.colors { colors[key] = color }
        var fonts = theme.fontSizes
        var native = theme.nativeFonts
        for (key, size) in fontSizes {
            fonts[key] = (size, theme.fontSizes[key]?.1 ?? "regular")
            native[key] = nil
        }
        let identity = LoomTheme.identity(colors, fonts, native, theme.isDark, theme.colorFilter, theme.fontFamily)
        let made = Applied(baseIdentity: theme.identity, baseColors: theme.colors, baseFontSizes: theme.fontSizes, baseNativeFonts: theme.nativeFonts,
                           isDark: theme.isDark, colorFilter: theme.colorFilter, fontFamily: theme.fontFamily, colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
        lock.lock()
        applied = made
        computeCount += 1
        lock.unlock()
        theme.restyle(colors: colors, fontSizes: fonts, nativeFonts: native, identity: identity)
    }
}

extension LoomTheme {
    public static func usesDocumentTokens(_ meta: LoomRecord) -> Bool {
        meta["tokens"] != nil || meta["tokensState"]?.asString != nil
    }

    public func applyingDocumentTokens(_ meta: LoomRecord, state: Value? = nil) -> LoomTheme {
        var overrides: [(String, Value)] = []
        if case let .record(tokens)? = meta["tokens"] { overrides += tokens.dictionary.map { ($0.key, $0.value) } }
        if case let .record(tokens)? = state { overrides += tokens.dictionary.map { ($0.key, $0.value) } }
        guard !overrides.isEmpty else { return self }
        var colors = self.colors
        for (name, value) in overrides {
            guard let text = value.asString, let ref = ColorRef(string: text), let color = colorOrNil(ref) else { continue }
            colors[name] = color
        }
        guard colors != self.colors else { return self }
        var theme = self
        theme.colors = colors
        return theme
    }
}
