#if os(Windows)
import Foundation
import LoomGeometry

public struct LoomTextAttributes {
    public private(set) var style: LoomTextStyle

    public init(font: LoomFont) {
        style = LoomTextStyle(font: font, ink: .context)
    }

    public mutating func strike() {
        style.strike = true
    }

    public mutating func legacyStrike(_ font: LoomFont) {
        style.legacyStrike = LoomTextFont(font).capHeight
    }

    public mutating func underline() {
        style.underline = true
    }

    public mutating func truncationToken() {}

    public mutating func ink(_ index: Int, _ color: LoomCGColor) {
        style.ink = .color(color)
        style.inkIndex = index
    }
}

struct LoomTextSpan {
    var start: Int
    var length: Int
    var style: LoomTextStyle
}

public struct LoomStyledText {
    let units: [UInt16]
    let spans: [LoomTextSpan]

    public init(_ text: String, _ attributes: LoomTextAttributes) {
        units = Array(text.utf16)
        spans = units.isEmpty ? [] : [LoomTextSpan(start: 0, length: units.count, style: attributes.style)]
    }

    init(units: [UInt16], spans: [LoomTextSpan]) {
        self.units = units
        self.spans = spans
    }

    public var length: Int { units.count }

    public var string: String { String(decoding: units, as: UTF16.self) }

    public var runs: [LoomTextRun] {
        var out: [LoomTextRun] = []
        out.reserveCapacity(spans.count)
        var i = 0
        while i < spans.count {
            let style = spans[i].style
            let start = spans[i].start
            var end = start + spans[i].length
            i += 1
            while i < spans.count, spans[i].style == style {
                end += spans[i].length
                i += 1
            }
            out.append(LoomTextRun(text: String(decoding: units[start..<end], as: UTF16.self), style: style))
        }
        return out
    }

    public var hasStrike: Bool {
        spans.contains { $0.style.strike }
    }

    public func ink(near index: Int) -> Int {
        guard !spans.isEmpty else { return 0 }
        let index = max(0, min(index, units.count - 1))
        var i = spans.count - 1
        while i >= 0 {
            if spans[i].start <= index, let ink = spans[i].style.inkIndex { return ink }
            i -= 1
        }
        for span in spans where span.start > index {
            if let ink = span.style.inkIndex { return ink }
        }
        return 0
    }
}

public struct LoomStyledTextBuilder {
    private final class Storage {
        let units: [UInt16]
        var spans: [LoomTextSpan]

        init(_ units: [UInt16], _ spans: [LoomTextSpan]) {
            self.units = units
            self.spans = spans
        }
    }

    private let storage: Storage

    public init(_ text: String, _ attributes: LoomTextAttributes) {
        let base = LoomStyledText(text, attributes)
        storage = Storage(base.units, base.spans)
    }

    public var length: Int { storage.units.count }

    public var text: LoomStyledText { LoomStyledText(units: storage.units, spans: storage.spans) }

    public func setBaseInk(_ index: Int, _ color: LoomCGColor) {
        for i in storage.spans.indices {
            storage.spans[i].style.ink = .color(color)
            storage.spans[i].style.inkIndex = index
        }
    }

    public func setInk(_ index: Int, _ color: LoomCGColor, in range: NSRange) {
        apply(range) { style in
            if style.ink != .context { style.ink = .color(color) }
            style.inkIndex = index
        }
    }

    public func hide(_ range: NSRange) {
        apply(range) { style in
            if style.ink != .context { style.ink = .color(.clear) }
            style.inkIndex = nil
        }
    }

    public func setFont(_ font: LoomFont, in range: NSRange) {
        apply(range) { $0.font = font }
    }

    public func strike(_ range: NSRange) {
        apply(range) { $0.strike = true }
    }

    public func underline(_ range: NSRange) {
        apply(range) { $0.underline = true }
    }

    public func kern(at index: Int) -> CGFloat {
        storage.spans.first { $0.start <= index && index < $0.start + $0.length }?.style.kern ?? 0
    }

    public func setKern(_ kern: CGFloat, in range: NSRange) {
        apply(range) { $0.kern = kern }
    }

    public func width(of range: NSRange) -> CGFloat {
        let start = max(0, range.location), end = min(length, range.location + range.length)
        guard start < end else { return 0 }
        var spans: [LoomTextSpan] = []
        for span in storage.spans {
            let s = max(span.start, start), e = min(span.start + span.length, end)
            if s < e { spans.append(LoomTextSpan(start: s - start, length: e - s, style: span.style)) }
        }
        return LoomTextShaper.line(LoomStyledText(units: Array(storage.units[start..<end]), spans: spans)).width
    }

    private func apply(_ range: NSRange, _ change: (inout LoomTextStyle) -> Void) {
        let start = max(0, range.location), end = min(length, range.location + range.length)
        guard start < end else { return }
        split(at: start)
        split(at: end)
        for i in storage.spans.indices where storage.spans[i].start >= start && storage.spans[i].start < end {
            change(&storage.spans[i].style)
        }
    }

    private func split(at offset: Int) {
        guard let i = storage.spans.firstIndex(where: { $0.start < offset && offset < $0.start + $0.length }) else { return }
        let span = storage.spans[i]
        storage.spans[i].length = offset - span.start
        storage.spans.insert(LoomTextSpan(start: offset, length: span.start + span.length - offset, style: span.style), at: i + 1)
    }
}

extension LoomTextShaper {
    public init(_ text: LoomStyledText) {
        self.init(runs: text.runs)
    }

    public static func line(_ text: LoomStyledText) -> LoomTextLine {
        LoomTextLine(runs: text.runs)
    }
}
#endif
