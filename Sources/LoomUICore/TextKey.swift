import Foundation
import LoomCore
import LoomGeometry

open class HostTextIdentity: NSObject {
    package let id: String
    package let generation: UInt64
    package let paletteIdentity: Int
    package let filterID: AnyHashable?
    package let smooth: Bool
    package let font: FontSpec

    package init(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?, smooth: Bool, font: FontSpec) {
        self.id = id
        self.generation = generation
        self.paletteIdentity = paletteIdentity
        self.filterID = filterID
        self.smooth = smooth
        self.font = font
    }

    override public var hash: Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(generation)
        hasher.combine(paletteIdentity)
        hasher.combine(filterID)
        hasher.combine(smooth)
        hasher.combine(font)
        return hasher.finalize()
    }

    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? HostTextIdentity else { return false }
        return matchesRegistration(id: other.id, generation: other.generation, paletteIdentity: other.paletteIdentity, filterID: other.filterID)
            && smooth == other.smooth && font == other.font
    }

    package func matchesRegistration(id: String, generation: UInt64, paletteIdentity: Int, filterID: AnyHashable?) -> Bool {
        self.id == id && self.generation == generation && self.paletteIdentity == paletteIdentity && self.filterID == filterID
    }
}

public struct TextKey: Hashable {
    package var text: String
    package var font: FontSpec
    package var lineLimit: Int
    package var align: Align
    package var strike: Bool
    package var underline: Bool
    package var markdown: String
    package var ink: ColorRef?
    package var boldInk: ColorRef?
    package var spans: Value
    package var linkWeight: String
    package var truncation: UInt8
    package var smooth: Bool
    package var host: HostTextIdentity?
    package var legacyStrike: Bool
    package var firstLineIndent: CGFloat
    package var hostFallback: Bool
    package var naturalAlignment: Bool
    package var secret: Bool

    package init(text: String, font: FontSpec, lineLimit: Int, align: Align, strike: Bool, underline: Bool, markdown: String = "", ink: ColorRef? = nil, boldInk: ColorRef? = nil, spans: Value = .null, linkWeight: String = "", truncation: UInt8 = 0, smooth: Bool = false, host: HostTextIdentity? = nil, legacyStrike: Bool = false, firstLineIndent: CGFloat = 0, hostFallback: Bool = false, naturalAlignment: Bool = false, secret: Bool = false) {
        self.text = text
        self.font = font
        self.lineLimit = lineLimit
        self.align = align
        self.strike = strike
        self.underline = underline
        self.markdown = markdown
        self.ink = ink
        self.boldInk = boldInk
        self.spans = spans
        self.linkWeight = linkWeight
        self.truncation = truncation
        self.smooth = smooth
        self.host = host
        self.legacyStrike = legacyStrike
        self.firstLineIndent = firstLineIndent
        self.hostFallback = hostFallback
        self.naturalAlignment = naturalAlignment
        self.secret = secret
    }

    package static let balance: UInt8 = 3
    package var truncates: Bool { truncation == 1 || truncation == 2 }

    public func hash(into h: inout Hasher) {
        if spans.isNull {
            h.combine(text)
        } else {
            h.combine(spans)
        }
        h.combine(font.size)
        h.combine(lineLimit)
        if firstLineIndent > 0 { h.combine(firstLineIndent) }
        if let host { h.combine(host) }
        if naturalAlignment { h.combine(naturalAlignment) }
    }
}

package struct TextInk: Equatable {
    package let ref: ColorRef?
    package let fallback: String

    package init(ref: ColorRef?, fallback: String) {
        self.ref = ref
        self.fallback = fallback
    }
}

extension TextKey {
    package init(_ e: Element, style s: ElementStyle, text: String) {
        let text = s.spans.isNull ? text : ""
        self.init(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, markdown: s.markdown, ink: TextKey.ink(text, e, s), boldInk: s.markdownInk, spans: s.spans, linkWeight: s.markdownLink, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment)
    }

    package init(secret text: String, _ e: Element, style s: ElementStyle) {
        self.init(text: text, font: e.effectiveFont, lineLimit: s.lineLimit, align: s.textAlign, strike: s.strikethrough, underline: s.underline, truncation: s.truncation, smooth: s.smoothFonts, legacyStrike: s.legacyStrike, firstLineIndent: s.firstLineIndent, naturalAlignment: s.naturalTextAlignment, secret: true)
    }

    package static func ink(_ text: String, _ e: Element, _ s: ElementStyle) -> ColorRef? {
        if case let .spans(parsed) = s.spans, parsed.isPlain, s.markdown.isEmpty { return nil }
        if !s.spans.isNull || s.markdown == LoomRichMarkdown.mode { return e.effectiveForeground ?? .token("text") }
        guard !s.markdown.isEmpty, text.contains("[") || (s.markdownInk != nil && text.contains("**")) else { return nil }
        return e.effectiveForeground ?? .token("text")
    }
}

extension TextKey {
    package static func hostID(_ spans: Value) -> String? {
        guard case let .list(items) = spans, items.count == 1, case let .record(record) = items[0],
              let id = record["host"]?.asString, !id.isEmpty else { return nil }
        return id
    }

    package var hostFallbackKey: TextKey {
        var fallback = self
        if case let .list(items) = spans, case var .record(record) = items[0] {
            record["host"] = nil
            record["gen"] = nil
            fallback.spans = .list([.record(record)])
        }
        fallback.host = nil
        fallback.hostFallback = true
        return fallback
    }
}
