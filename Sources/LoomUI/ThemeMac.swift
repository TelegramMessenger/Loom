import AppKit
import LoomCore

enum LoomThemePlatform {
    static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> LoomColor {
        CGColor.loomSRGB(red: r, green: g, blue: b, alpha: a)
    }

    static func systemColors(dark: Bool) -> [String: LoomColor] {
        let named: [String: NSColor] = ["systemBlue": .systemBlue, "systemTeal": .systemTeal, "systemOrange": .systemOrange, "systemYellow": .systemYellow]
        var resolved: [String: CGColor] = [:]
        func resolve() {
            for (name, color) in named { resolved[name] = (color.usingColorSpace(.sRGB) ?? color).cgColor }
        }
        guard #available(macOS 10.14, *), let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else {
            resolve()
            return resolved
        }
        if #available(macOS 11.0, *) {
            appearance.performAsCurrentDrawingAppearance(resolve)
        } else {
            let saved = NSAppearance.current
            NSAppearance.current = appearance
            resolve()
            NSAppearance.current = saved
        }
        return resolved
    }

    static func srgbComponents(_ c: LoomColor) -> [Double]? {
        guard let converted = c.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count == 4 else { return nil }
        return parts.map { Double($0) }
    }

    static func mixedHSB(_ from: [Double], _ to: [Double], _ fraction: Double) -> LoomColor? {
        let a = LoomTheme.hsb(from), b = LoomTheme.hsb(to)
        var hue = b[0] - a[0]
        if hue > 0.5 { hue -= 1 }
        if hue < -0.5 { hue += 1 }
        let mixedHue = (a[0] + hue * fraction + 1).truncatingRemainder(dividingBy: 1)
        let c = LoomTheme.rgb(hue: mixedHue, saturation: a[1] + (b[1] - a[1]) * fraction, brightness: a[2] + (b[2] - a[2]) * fraction)
        let alpha = from[3] + (to[3] - from[3]) * fraction
        guard let space = NSColorSpace.genericRGB.cgColorSpace else { return nil }
        return CGColor(colorSpace: space, components: [CGFloat(c[0]), CGFloat(c[1]), CGFloat(c[2]), CGFloat(alpha)])
    }

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        let key = LoomTheme.MixKey(from: from, to: to, fraction: fraction)
        if let known = LoomTheme.mixes[key] { return known }
        guard let blendSpace = NSColorSpace.genericRGB.cgColorSpace, let outputSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let a = from.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let b = to.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let x = a.components, let y = b.components, x.count == 4, y.count == 4,
              let blended = CGColor(colorSpace: blendSpace, components: (0..<4).map { x[$0] + (y[$0] - x[$0]) * fraction }),
              let made = blended.converted(to: outputSpace, intent: .defaultIntent, options: nil) else { return nil }
        if LoomTheme.mixes.count > 64 { LoomTheme.mixes.removeAll() }
        LoomTheme.mixes[key] = made
        return made
    }

    static func brightness(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        guard let color = NSColor(cgColor: c)?.usingColorSpace(.deviceRGB) else { return nil }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(hue: hue, saturation: saturation, brightness: brightness * amount, alpha: alpha).cgColor
    }

    static func avatar(_ size: FontSize) -> LoomFont {
        if #available(macOS 10.15, *) { return LoomFontFamily.rounded.font(size, weight: .bold) }
        return LoomFont.named(".SFCompactRounded-Semibold", size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }

    static func designed(_ design: String, size: CGFloat, weight: LoomFontWeight, italic: Bool) -> LoomFont {
        let base = LoomFont.systemFont(ofSize: size, weight: weight)
        if design == "monospaced" { return LoomFontFamily.styled(.loomMonospaced(ofSize: size, weight: weight), italic: italic) }
        let face = LoomFontFamily.styled(base.designed(design, size: size), italic: italic)
        return italic && !face.native.fontDescriptor.symbolicTraits.contains(.italic) ? LoomFontFamily.styled(base, italic: true) : face
    }

    static func hostFont(size: CGFloat, weight: LoomFontWeight) -> LoomFont? {
        LoomTextMetrics.hostFont(size: size, weight: weight)
    }
}

public struct LoomUIContext {
    #if DEBUG
    public struct LiveAppearance {
        let theme: (LoomTheme) -> LoomTheme
        let observe: (@escaping () -> Void) -> LoomLiveRevisions.Subscription

        public init(theme: @escaping (LoomTheme) -> LoomTheme,
                    observe: @escaping (@escaping () -> Void) -> LoomLiveRevisions.Subscription) {
            self.theme = theme
            self.observe = observe
        }
    }

    public var liveAppearance: LiveAppearance?
    #endif
    public var theme: LoomTheme
    public var localize: (String) -> String
    public var locale: Locale?
    public var timeZone: TimeZone?
    public var nativeControls: Set<NodeKind>
    public var makeNativeControl: LoomNativeControlFactory?
    public var measureNativeControl: LoomNativeControlMeasure?
    public var previewNativeControl: LoomNativeControlPreview?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?
    public var usesFrameTimers = false
    public var maximumElements = LoomRuntimeLimits.elements
    public var virtualizesLists = true
    public var libraries: LoomLibraries = .standard
    public var format: ((String, [Value]) -> String?)?
    public var textMenu: LoomTextMenuPresenter?
    public var profiler: LoomProfiler?
    public var copyText: LoomTextCopier?
    public var copyAttributedText: LoomAttributedTextCopier?

    public func makeEnvironment() -> LoomEnvironment {
        ContextEnvironment(self)
    }

    public init(theme: LoomTheme, localize: @escaping (String) -> String, nativeControls: Set<NodeKind> = [], makeNativeControl: LoomNativeControlFactory? = nil, measureNativeControl: LoomNativeControlMeasure? = nil) {
        self.theme = theme
        self.localize = localize
        self.nativeControls = nativeControls
        self.makeNativeControl = makeNativeControl
        self.measureNativeControl = measureNativeControl
    }
}

final class ContextEnvironment: LoomEnvironment, LoomTextFontProvider, LoomSpanTextLayout, LoomSeedObserver {
    var onSeed: ((Int) -> Void)?
    func seed(_ value: Int) { onSeed?(value) }
    var theme: LoomTheme {
        didSet { detachedTextSystem?.theme = theme }
    }
    weak var textSystem: TextSystem?
    private var detachedTextSystem: TextSystem?
    let localize: (String) -> String
    let locale: Locale?
    let timeZone: TimeZone?
    var loomLocale: Locale { locale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { timeZone ?? LoomEnvironmentDefaults.timeZone }
    let format: ((String, [Value]) -> String?)?
    init(_ context: LoomUIContext) {
        self.theme = context.theme
        self.localize = context.localize
        self.locale = context.locale
        self.timeZone = context.timeZone
        self.format = context.format
    }
    func localized(_ key: String) -> String { localize(key) }
    func formatted(_ key: String, _ args: [Value]) -> String? { format?(key, args) }
    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
        theme.font(FontSpec(style: style, size: size, weight: weight))
    }
    func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
        if let textSystem {
            detachedTextSystem = nil
            return textSystem.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
        }
        let detached = detachedTextSystem ?? TextSystem(theme: theme, hostTextRegistry: nil)
        detachedTextSystem = detached
        return detached.spanSize(spans, style: style, maxWidth: maxWidth, lineLimit: lineLimit)
    }
}
