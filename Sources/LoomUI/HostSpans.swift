import Foundation
import LoomCore

private struct LineKey: Hashable {
    let bytes: [UInt8]
    let font: FontSpec
    let width: CGFloat
    let limit: Int?
}

private enum LineFrames {
    private static let lock = NSLock()
    private static var revision = 0
    private static var frames = LoomTextMeasure.MeasureCache<LineKey, [CGRect]>(limit: 256)

    static func value(for key: LineKey, revision wanted: Int) -> [CGRect]? {
        lock.lock()
        defer { lock.unlock() }
        return revision == wanted ? frames[key] : nil
    }

    static func insert(_ value: [CGRect], for key: LineKey, revision current: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard current >= revision else { return }
        if current > revision {
            frames = .init(limit: 256)
            revision = current
        }
        frames.insert(value, for: key)
    }
}

extension LoomTextMetrics {
    public static func containerSize(_ text: String, font spec: FontSpec, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        LoomTextMeasure.containerSize(text, font: font(spec), width: width)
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
        let epoch = fontsRevision
        if let cached = LineFrames.value(for: key, revision: epoch) { return cached }
        let result = measure()
        if fontsRevision == epoch { LineFrames.insert(result, for: key, revision: epoch) }
        return result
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
