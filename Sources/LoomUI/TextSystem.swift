import LoomPlatform
#if canImport(CoreText)
import CoreText
#endif
import LoomCore

final class RegisteredHostTextIdentity: HostTextIdentity {
    var raster: (key: TextRasterizer.Key, image: LoomCGImage)?
}

#if canImport(CoreText)
extension TextBox {
    func ink() -> CGRect? {
        if key.host != nil {
            if let hostInk { return hostInk }
            var out = hostGlyphInk ?? TextBox.inkBounds(lines: lines, origins: origins)
            for fill in backgroundFills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for fill in fills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for line in hostLineFills {
                for fill in line where !fill.rect.isEmpty { out = out.union(fill.rect) }
            }
            if let bounds = hostDecoration?.bounds, !bounds.isEmpty { out = out.union(bounds) }
            let resolved = out.isNull ? .zero : out
            hostInk = resolved
            return resolved
        }
        guard backgrounds.isEmpty, images.isEmpty, spoilers.isEmpty, quotes.isEmpty else { return nil }
        let decorated = key.underline || key.strike || !key.spans.isNull || key.markdown == LoomRichMarkdown.mode
        return glyphInk(decorated: decorated)
    }
}
#endif

public final class TextSystem: TextMeasurer {
    let engine: LoomTextEngine

    public var theme: LoomTheme {
        get { engine.theme }
        set { engine.theme = newValue }
    }
    weak var images: LoomImageSource? {
        didSet { engine.images = images }
    }
    var scale: CGFloat {
        get { engine.scale }
        set { engine.scale = newValue }
    }

    var sharedBoxes: LoomSharedTextBoxes? {
        get { engine.sharedBoxes }
        set { engine.sharedBoxes = newValue }
    }
    var hostBoxKeyCount: Int { engine.hostBoxKeyCount }
    var onHostLayoutInvalidated: ((Element) -> Void)? {
        get { engine.onHostLayoutInvalidated }
        set { engine.onHostLayoutInvalidated = newValue }
    }
    var hostTextTrust: LoomTrust {
        get { engine.hostTextTrust }
        set { engine.hostTextTrust = newValue }
    }
    var requiresMainThreadHostText: Bool { engine.requiresMainThreadHostText }
    func setRequiresMainThreadHostText(_ required: Bool) { engine.setRequiresMainThreadHostText(required) }
    var cacheLimit: Int {
        get { engine.cacheLimit }
        set { engine.cacheLimit = newValue }
    }
    var cacheUnitLimit: Int {
        get { engine.cacheUnitLimit }
        set { engine.cacheUnitLimit = newValue }
    }
    var learnedVersion: Int { engine.learnedVersion }
    public var mainLayouts: Int { engine.mainLayouts }
    public var hits: Int { engine.hits }
    public var warmed: Int { engine.warmed }
    var evictions: Int { engine.evictions }
    public var layouts: Int { engine.layouts }
    var currentGeneration: Int { engine.currentGeneration }
    static let parallelMinimum = LoomTextEngine.parallelMinimum
    var deferring: Bool {
        get { engine.deferring }
        set { engine.deferring = newValue }
    }

    public var measureNativeControl: LoomNativeControlMeasure?
    public var measureMedia: LoomNativeControlMeasure?

    public init(theme: LoomTheme) {
        engine = LoomTextEngine(theme: theme, host: LoomHostTextBridge(registry: nil))
    }

    init(theme: LoomTheme, hostTextRegistry: LoomHostText?) {
        engine = LoomTextEngine(theme: theme, host: LoomHostTextBridge(registry: hostTextRegistry))
    }

    #if canImport(CoreText)
    public static func prepareSingleLine(_ text: NSAttributedString, maxWidth: CGFloat) -> LoomHostTextLayout? {
        prepareSingleLine(text, maxWidth: maxWidth, centered: true)
    }

    public static func prepareSingleLine(_ text: NSAttributedString, maxWidth: CGFloat, centered: Bool) -> LoomHostTextLayout? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = text.attribute(.font, at: 0, effectiveRange: nil) as? LoomFont else { return nil }
        let untruncated = LoomTextShaper(text).line(from: 0, count: text.length, offset: 0)
        let line: LoomTextLine
        if untruncated.trimmedWidth > maxWidth {
            let token = LoomTextShaper.line(NSAttributedString(string: "…", attributes: text.attributes(at: 0, effectiveRange: nil)))
            line = untruncated.truncated(to: maxWidth, .end, token: token) ?? token
        } else {
            line = untruncated
        }
        let lineHeight = LoomTextFont(font).lineHeight
        let spacing = floor(lineHeight * 0.12)
        let size = CGSize(width: ceil(line.trimmedWidth), height: lineHeight + spacing)
        let x = centered ? line.penOffset(flush: 0.5, width: size.width) : 0
        let origin = CGPoint(x: x, y: lineHeight - spacing * 2)
        return LoomHostTextLayout(lines: [line.ct], origins: [origin], size: size, lineHeight: lineHeight,
                                  string: text, paletteIdentity: 0, supported: true)
    }

    public enum AttributedTextAlignment {
        case leading
        case center
        case trailing
        case natural
        case naturalTrailing
    }

    public static func prepareParagraph(_ text: NSAttributedString, maxWidth: CGFloat, centered: Bool) -> LoomHostTextLayout? {
        return shapeAttributedText(text, maxWidth: maxWidth, alignment: centered ? .center : .leading)
    }
    #endif

    public static func singleLineHeight(for font: LoomFont) -> CGFloat {
        let height = LoomTextFont(font).lineHeight
        return height + floor(height * 0.12)
    }

    #if canImport(CoreText)
    private static func lastAttributedLine(_ text: NSAttributedString, shaper: LoomTextShaper,
                                           font: LoomFont, start: Int, maxWidth: CGFloat,
                                           truncation: LoomTextTruncation, useContextColor: Bool = false) -> (line: LoomTextLine, truncated: Bool, source: LoomTextLine?) {
        let original = shaper.line(from: start, count: text.length - start, offset: 0)
        guard original.trimmedWidth >= maxWidth else { return (original, false, nil) }

        let colorIndex = min(text.length - 1, start + max(1, shaper.clusterCount(from: start, width: maxWidth)) - 1)
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        let contextColor = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
        if let color = text.attribute(.foregroundColor, at: colorIndex, effectiveRange: nil) {
            attributes[.foregroundColor] = color
        } else if useContextColor {
            attributes[contextColor] = true
        } else {
            attributes[.foregroundColor] = LoomColor.black
        }
        attributes[TextBox.truncationTokenKey] = true
        let token = LoomTextShaper.line(NSAttributedString(string: "…", attributes: attributes))
        return (original.truncated(to: maxWidth, truncation, token: token) ?? token, true, original)
    }

    public static func shapeAttributedText(_ text: NSAttributedString, maxWidth: CGFloat, alignment: AttributedTextAlignment, lineLimit: Int? = nil, truncation: CTLineTruncationType = .end) -> LoomHostTextLayout? {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0,
              let font = text.attribute(.font, at: 0, effectiveRange: nil) as? LoomFont else { return nil }

        let shaper = LoomTextShaper(text)
        let mode: LoomTextTruncation = truncation == .start ? .start : (truncation == .middle ? .middle : .end)
        let lineHeight = LoomTextFont(font).lineHeight
        let spacing = floor(lineHeight * 0.12)
        var lines: [CTLine] = []
        var width: CGFloat = 0
        let string = text.string as NSString
        var index = 0
        while index < text.length {
            let line: LoomTextLine
            if lines.count + 1 == lineLimit {
                line = lastAttributedLine(text, shaper: shaper, font: font, start: index, maxWidth: maxWidth, truncation: mode).line
                index = text.length
            } else {
                let suggested = shaper.breakCount(from: index, width: maxWidth)
                let count = suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: index).length
                line = shaper.line(from: index, count: count, offset: 100)
                index += count
            }
            width = max(width, ceil(line.trimmedWidth))
            lines.append(line.ct)
        }

        let origins = lines.enumerated().map { index, ct in
            let line = LoomTextLine(ct)
            let flush: Double
            switch alignment {
            case .leading:
                flush = 0
            case .center:
                flush = 0.5
            case .trailing:
                flush = 1
            case .natural, .naturalTrailing:
                let rightAligned = index + 1 == lineLimit ? line.containsRightToLeft : line.firstRunIsRightToLeft
                flush = (rightAligned == (alignment == .natural)) ? 1 : 0
            }
            let x = flush == 0 && alignment != .naturalTrailing ? 0 : line.penOffset(flush: CGFloat(flush), width: width)
            return CGPoint(x: x, y: CGFloat(index) * (lineHeight + spacing) + lineHeight - spacing * 2)
        }
        let size = CGSize(width: width, height: CGFloat(lines.count) * (lineHeight + spacing))
        return LoomHostTextLayout(lines: lines, origins: origins, size: size, lineHeight: lineHeight,
                                  string: text, paletteIdentity: 0, supported: true)
    }
    #endif

    public func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        if element.kind == .media { return measureMedia?(element, maxWidth) }
        if element.kind == .segments {
            let segments = segmentsBox(element)
            if element.style.overlapping {
                let height = element.style.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
                return CGSize(width: segments.overlappingFrames.last?.maxX ?? 0, height: height)
            }
        }
        #if canImport(AppKit) || os(Windows)
        if element.kind == .tokenField { return LoomTokenFieldControl.measure(element, maxWidth: maxWidth, theme: theme) }
        #endif
        if element.kind == .chartLegend { return ChartLegendLayer.measure(element, maxWidth: maxWidth) }
        if element.kind == .chart { return ChartLegendLayer.measureChart(element, maxWidth: maxWidth) }
        if let m = measureNativeControl?(element, maxWidth) { return m }
        if element.kind == .segments, !element.style.overlapping, element.style.width == nil, element.style.maxWidth != .infinity, element.style.widthPercent == nil {
            let segments = segmentsBox(element)
            let needed = segments.sizes.reduce(LoomSegmentsGeometry.lensInset * 2) { $0 + ceil($1.width) + LoomSegmentsGeometry.itemInset * 2 }
            let standard = CGFloat(max(1, segments.boxes.count)) * 68 + 6
            if needed > standard || segments.hasIcons {
                let height = element.style.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height
                return CGSize(width: maxWidth.isFinite ? min(needed, segments.hasIcons ? maxWidth : max(standard, maxWidth)) : needed, height: height)
            }
        }
        if element.kind == .textField, LoomMultilineField.applies(element) {
            return LoomMultilineField.size(element, font: cachedFont(element.effectiveFont), maxWidth: maxWidth)
        }
        return nil
    }

    public func reset() { engine.reset() }

    func setLiveResizing(_ active: Bool) { engine.setLiveResizing(active) }
    func learnedWidths(_ node: Int32) -> [CGFloat] { engine.learnedWidths(node) }
    func forgetWidths() { engine.forgetWidths() }
    func cachedWidths(_ k: TextKey) -> [CGFloat] { engine.cachedWidths(k) }
    func dropSizedBoxes() { engine.dropSizedBoxes() }
    func setSecretText(_ text: String?, for name: String) -> Bool { engine.setSecretText(text, for: name) }
    func secretText(for name: String) -> String? { engine.secretText(for: name) }
    func needsShaping(_ e: Element) -> TextKey? { engine.needsShaping(e) }
    func cachedFont(_ spec: FontSpec) -> LoomFont { engine.cachedFont(spec) }
    func refreshPaintOnly(_ e: Element) { engine.refreshPaintOnly(e) }
    func prepare(_ jobs: [(key: TextKey, widths: [CGFloat])], attach owners: [Element]? = nil) { engine.prepare(jobs, attach: owners) }
    func isCached(_ k: TextKey, width: CGFloat) -> Bool { engine.isCached(k, width: width) }
    func cachedBox(_ k: TextKey, width: CGFloat, generation: Int? = nil) -> TextBox? { engine.cachedBox(k, width: width, generation: generation) }
    func takeDeferred() -> [(element: Element, key: TextKey, width: CGFloat)] { engine.takeDeferred() }
    func box(_ e: Element, maxWidth: CGFloat) -> TextBox { engine.box(e, maxWidth: maxWidth) }
    func box(for k: TextKey) -> TextBox { engine.box(for: k) }
    func adopt(_ b: TextBox) -> Bool { engine.adopt(b) }
    public func warm(_ keys: [TextKey]) { engine.warm(keys) }
    func warm(_ jobs: [(key: TextKey, widths: [CGFloat])], generation g: Int) { engine.warm(jobs, generation: g) }
    func layout(_ k: TextKey, width: CGFloat, generation g: Int?) -> TextBox? { engine.layout(k, width: width, generation: g) }

    public static func key(text: String, like e: Element) -> TextKey {
        TextKey(e, style: e.style, text: text)
    }

    static func hasEmoji(_ s: ElementStyle) -> Bool {
        let spans = s.spans
        return !spans.isNull && LoomSpans.hasEmoji(spans)
    }

    static func hasSpoilers(_ s: ElementStyle) -> Bool {
        if !s.spans.isNull { return LoomSpans.hasSpoiler(s.spans) || (s.markdown == LoomRichMarkdown.mode && s.text.contains("||")) }
        return s.markdown == LoomRichMarkdown.mode && s.text.contains("||")
    }

    public func fieldBaseline(_ element: Element, height: CGFloat) -> CGFloat? {
        guard element.kind == .textField, !LoomMultilineField.applies(element),
              let metrics = Self.fieldMetrics(cachedFont(element.effectiveFont)) else { return nil }
        return (height - metrics.height) / 2 + metrics.baseline
    }

    private static let fieldMetricsLock = NSLock()
    private static var fieldMetricsCache: [String: (height: CGFloat, baseline: CGFloat)] = [:]

    static func fieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat)? {
        let key = font.fontName + "|" + String(Double(font.pointSize))
        fieldMetricsLock.lock()
        let cached = fieldMetricsCache[key]
        fieldMetricsLock.unlock()
        if let cached { return cached }
        guard Thread.isMainThread else { return nil }
        let metrics = measureFieldMetrics(font)
        fieldMetricsLock.lock()
        if fieldMetricsCache.count > 64 { fieldMetricsCache.removeAll() }
        fieldMetricsCache[key] = metrics
        fieldMetricsLock.unlock()
        return metrics
    }

    public func firstBaseline(_ element: Element) -> CGFloat? {
        if let c = element.textLayout as? CounterBox { return c.baseline }
        return (element.textLayout as? TextBox)?.origins.first?.y
    }

    public func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        if !element.style.counter.isEmpty { return counterBox(element).size }
        return engine.measureText(element, maxWidth: maxWidth)
    }

    public func imageSize(_ element: Element) -> CGSize { engine.imageSize(element) }
}
