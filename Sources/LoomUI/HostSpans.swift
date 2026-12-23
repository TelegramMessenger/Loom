import Foundation
import LoomCore

public enum LoomTextMetrics {
    public typealias HostFonts = (_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont

    private static let lock = NSLock()
    private static var fonts: [FontSpec: LoomFont] = [:]
    private static var hostFonts: HostFonts?
    private static var hostDigitFonts: HostFonts?
    private static var revision = 0
    private static let fontLimit = 64
    private struct LineKey: Hashable {
        let bytes: [UInt8]
        let font: FontSpec
        let width: CGFloat
        let limit: Int?
    }
    private static var frames = LoomTextMeasure.MeasureCache<LineKey, [CGRect]>(limit: 256)

    public static func setHostFonts(_ provider: HostFonts?, digits: HostFonts? = nil) {
        lock.lock()
        hostFonts = provider
        hostDigitFonts = digits
        revision += 1
        frames = .init(limit: 256)
        fonts.removeAll(keepingCapacity: true)
        lock.unlock()
        LoomTextMeasure.setHostFont(provider, digits: digits)
    }

    static func hostFont(size: CGFloat, weight: LoomFontWeight) -> LoomFont? {
        lock.lock()
        let provider = hostFonts
        lock.unlock()
        return provider?(size, weight)
    }

    public static var fontsRevision: Int {
        lock.lock()
        defer { lock.unlock() }
        return revision
    }

    static func font(_ spec: FontSpec, theme: LoomTheme? = nil) -> LoomFont {
        if let theme, theme.fontFamily != nil, spec.designName != "app" {
            return theme.font(spec)
        }
        guard spec.style == nil, let size = spec.size else { return (theme ?? .light).font(spec) }
        lock.lock()
        if let font = fonts[spec] {
            lock.unlock()
            return font
        }
        let plain = spec.monospaced != true && (spec.designName == nil || spec.designName == "app") && spec.featureSet == 0
        let provider = plain ? (spec.digits == true ? hostDigitFonts : hostFonts) : nil
        let resolvedRevision = revision
        lock.unlock()
        let font = provider.map { $0(size, LoomTheme.weight(spec.weight ?? "regular")) } ?? LoomTheme.light.font(spec)
        lock.lock()
        if revision == resolvedRevision {
            if fonts.count >= fontLimit { fonts.removeAll(keepingCapacity: true) }
            fonts[spec] = font
        }
        lock.unlock()
        return font
    }

    public static func width(_ text: String, font spec: FontSpec, trailingWhitespace: Bool = true) -> CGFloat {
        TextSystem.backend.width(text, font: spec, trailingWhitespace: trailingWhitespace, palette: LoomTheme.light)
    }

    public static func drawingSize(_ text: String, font spec: FontSpec) -> CGSize {
        LoomCoreTextBackend.Label(text, font: font(spec)).size
    }

    public static func containerSize(_ text: String, font spec: FontSpec, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        LoomTextMeasure.containerSize(text, font: font(spec), width: width)
    }

    public static func hostSize(_ text: String, font spec: FontSpec, maxWidth: CGFloat = .greatestFiniteMagnitude, lineLimit: Int? = nil) -> CGSize {
        TextSystem.backend.layout(LoomTextRequest(text, font: spec, maxWidth: maxWidth, lineLimit: lineLimit ?? 0), palette: LoomTheme.light)?.size ?? .zero
    }

    public static func lineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.backend.lineHeight(spec, palette: LoomTheme.light)
    }

    public static func singleLineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.singleLineHeight(for: font(spec))
    }

    public static func lineFrames(_ text: LoomRichText, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        guard let string = LoomSpanShaper.attributed(text, font: spec, color: nil, theme: .light, resolvesInk: false) else { return [] }
        return TextSystem.shapeAttributedParagraph(LoomCoreTextBackend.Label(input: string.text), width: width, lineLimit: lineLimit).lines.map(\.frame)
    }

    public static func lineFrames(_ text: String, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        func measure() -> [CGRect] {
            lineFrames(LoomRichText(string: text, runs: []), font: spec, width: width, lineLimit: lineLimit)
        }
        guard text.utf8.count <= 256, width.isFinite else { return measure() }
        let key = LineKey(bytes: Array(text.utf8), font: spec, width: width, limit: lineLimit)
        lock.lock()
        let cached = frames[key]
        let epoch = revision
        lock.unlock()
        if let cached { return cached }
        let result = measure()
        lock.lock()
        if revision == epoch { frames.insert(result, for: key) }
        lock.unlock()
        return result
    }
}

extension TextSystem {
    private static let backendLock = NSLock()
    private static var activeBackend: LoomTextBackend = LoomCoreTextBackend.shared

    public static var backend: LoomTextBackend {
        get {
            backendLock.lock()
            defer { backendLock.unlock() }
            return activeBackend
        }
        set {
            backendLock.lock()
            let previous = activeBackend
            activeBackend = newValue
            backendLock.unlock()
            withExtendedLifetime(previous) {}
        }
    }

    public static func layout(_ request: LoomTextRequest, palette: LoomTextPalette) -> LoomTextLayout? {
        backend.layout(request, palette: palette)
    }

    public static func shapeSpans(_ request: LoomTextRequest, theme: LoomTheme) -> LoomHostTextLayout? {
        (layout(request, palette: theme) as? LoomCoreTextLayout)?.host
    }

    public static func shapeSpans(_ text: LoomRichText, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: AttributedTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        shapeSpans(text.runs.isEmpty ? LoomParsedSpans(plain: text.string) : LoomParsedSpans(text), font: font, color: color, theme: theme,
                   maxWidth: maxWidth, alignment: alignment, lineLimit: lineLimit, truncation: truncation)
    }

    public static func shapeSpans(_ text: LoomParsedSpans, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: AttributedTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        let request = LoomTextRequest(text: text, font: font, color: color, maxWidth: maxWidth, lineLimit: lineLimit ?? 0,
                                      alignment: alignment, truncation: truncation)
        return shapeSpans(request, theme: theme)
    }

    public static func shapeSpans(_ text: String, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                                  alignment: AttributedTextAlignment = .natural, lineLimit: Int? = nil,
                                  truncation: LoomTextTruncation = .end) -> LoomHostTextLayout? {
        shapeSpans(LoomParsedSpans(plain: text), font: font, color: color, theme: theme, maxWidth: maxWidth, alignment: alignment,
                   lineLimit: lineLimit, truncation: truncation)
    }
}

public struct LoomHostTextPublication {
    public let size: CGSize
    public let spans: Value
}

extension LoomHostText {
    @discardableResult
    public func publish(_ id: String, spans: Value, font: FontSpec, color: ColorRef? = nil, theme: LoomTheme, maxWidth: CGFloat,
                        alignment: TextSystem.AttributedTextAlignment = .natural, lineLimit: Int? = nil, fixedColors: Bool = true) -> LoomHostTextPublication? {
        let parsed: LoomParsedSpans
        if case let .spans(value) = spans, !value.isEmpty || value.string.isEmpty {
            parsed = value
        } else {
            let rich = LoomSpans.parse(spans)
            parsed = rich.runs.isEmpty ? LoomParsedSpans(plain: rich.string) : LoomParsedSpans(rich)
        }
        guard !parsed.string.isEmpty, let layout = TextSystem.shapeSpans(parsed, font: font, color: color, theme: theme, maxWidth: maxWidth,
                                                                   alignment: alignment, lineLimit: lineLimit) else {
            unregister(id)
            return nil
        }
        let generation = register(id, fixedColors ? layout.withFixedColors() : layout)
        return LoomHostTextPublication(size: layout.size, spans: LoomHostText.spans(id: id, generation: generation, text: parsed.string))
    }
}
