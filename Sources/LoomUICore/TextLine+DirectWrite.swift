#if os(Windows)
import Foundation
import LoomGeometry
import LoomGraphics

public enum LoomTextInk: Equatable {
    case none
    case context
    case color(LoomCGColor)
}

public struct LoomTextStyle: Equatable {
    public var font: LoomDirectWriteFont
    public var ink: LoomTextInk
    public var inkIndex: Int?
    public var strike = false
    public var legacyStrike: CGFloat?
    public var underline = false
    public var kern: CGFloat = 0

    public init(font: LoomDirectWriteFont, ink: LoomTextInk = .none) {
        self.font = font
        self.ink = ink
    }
}

public struct LoomTextRun: Equatable {
    public var text: String
    public var style: LoomTextStyle

    public init(text: String, style: LoomTextStyle) {
        self.text = text
        self.style = style
    }
}

package typealias LoomTextLines = [LoomTextLine]
public typealias LoomNativeTextLine = LoomTextLine

public struct LoomTextLine {
    let native: TextLine
    private let source: [LoomTextRun]
    private let runs: [Int32]
    private let glyphs: [Float]
    private let inks: [LoomTextInk]
    private let rightToLeft: Bool

    public init(_ text: String, style: LoomTextStyle) {
        self.init(runs: [LoomTextRun(text: text, style: style)])
    }

    public init(runs: [LoomTextRun]) {
        let (layout, length) = Self.layout(runs)
        self.init(native: try! layout.createLine(0, length)!, source: runs, inks: runs.map(\.style.ink))
    }

    init(native: TextLine, source: [LoomTextRun], inks: [LoomTextInk]) {
        self.native = native
        self.source = source
        self.inks = inks
        runs = try! native.runs()
        glyphs = try! native.glyphs()
        rightToLeft = native.isRightToLeft
    }

    static func layout(_ runs: [LoomTextRun]) -> (TextLayout, Int32) {
        let layout = try! FontSystem.createTextLayout(runs.map(\.text).joined())!
        var start: Int32 = 0
        for (tag, run) in runs.enumerated() {
            let length = Int32(run.text.utf16.count)
            guard length > 0 else { continue }
            let font = run.style.font
            try! layout.addSpan(start, length, font.familyName, Float(font.pointSize), font.weight.directWrite, font.isItalic, font.monospacedDigits ? 1 : 0, Float(run.style.kern), Int32(tag))
            start += length
        }
        return (layout, start)
    }

    package var base: LoomNativeTextLine { self }

    package func runs(resolving color: LoomCGColor, inks colors: [LoomCGColor]) -> [LoomTextRun] {
        source.enumerated().map { tag, run in
            var run = run
            run.style.ink = .color(ink(tag, colors) ?? color)
            run.style.inkIndex = nil
            return run
        }
    }

    public var range: NSRange { NSRange(location: Int(native.start), length: Int(native.length)) }

    public var width: CGFloat { CGFloat(native.width) }

    package var metrics: LoomTextLineMetrics {
        LoomTextLineMetrics(width: width, ascent: CGFloat(native.ascent), descent: CGFloat(native.descent), leading: CGFloat(native.leading))
    }

    public var trailingWhitespaceWidth: CGFloat { CGFloat(native.trailingWhitespaceWidth) }

    public var trimmedWidth: CGFloat { width - trailingWhitespaceWidth }

    public var glyphCount: Int { glyphs.count / 5 }

    public var isLeftToRight: Bool { !containsRightToLeft }

    public var firstRunIsRightToLeft: Bool {
        var leftmost: Int?
        for g in stride(from: 0, to: glyphs.count, by: 5) where leftmost.map({ glyphs[g] < glyphs[$0 * 5] }) ?? true {
            leftmost = g / 5
        }
        return leftmost.map(isRightToLeft(glyph:)) ?? false
    }

    public func penOffset(flush: CGFloat, width: CGFloat) -> CGFloat {
        min(max(flush, 0), 1) * (width - trimmedWidth)
    }

    public func truncated(to width: CGFloat, token style: LoomTextStyle) -> LoomTextLine {
        let token = LoomTextLine("\u{2026}", style: style)
        return truncated(to: width, .end, token: token) ?? token
    }

    package func truncated(to width: CGFloat, _ mode: LoomTextTruncation, token: LoomTextLine) -> LoomTextLine? {
        guard self.width > width else { return self }
        let units = Array(source.map(\.text).joined().utf16)
        var whole = units.count
        while whole > 0, Self.isWhitespace(units, whole - 1) { whole -= 1 }
        if trimmedWidth <= width { return LoomTextLine(runs: Self.slice(source, 0, whole)) }
        guard token.width <= width else { return nil }
        let clusters = logicalClusters(count: units.count)
        let budget = width - token.width
        var head = 0, tail = clusters.count, used: CGFloat = 0
        if mode != .start {
            let limit = mode == .middle ? budget / 2 : budget
            while head < clusters.count, used + clusters[head].width <= limit {
                used += clusters[head].width
                head += 1
            }
        }
        if mode != .end {
            let limit = mode == .middle ? budget / 2 : budget
            var taken: CGFloat = 0
            while tail > head, taken + clusters[tail - 1].width <= limit {
                taken += clusters[tail - 1].width
                tail -= 1
            }
        }
        var prefixEnd = head > 0 ? clusters[head - 1].end : 0
        while prefixEnd > 0, Self.isWhitespace(units, prefixEnd - 1) { prefixEnd -= 1 }
        var suffixStart = tail < clusters.count ? clusters[tail].start : units.count
        while suffixStart < units.count, Self.isWhitespace(units, suffixStart) { suffixStart += 1 }
        return LoomTextLine(runs: Self.slice(source, 0, prefixEnd) + token.source + Self.slice(source, suffixStart, units.count))
    }

    private func logicalClusters(count: Int) -> [(start: Int, end: Int, width: CGFloat)] {
        var widths: [Int: CGFloat] = [:]
        let first = Int(native.start)
        for g in stride(from: 0, to: glyphs.count, by: 5) {
            widths[Int(glyphs[g + 3]) - first, default: 0] += CGFloat(glyphs[g + 2])
        }
        let starts = widths.keys.sorted()
        return starts.indices.map { i in (starts[i], i + 1 < starts.count ? starts[i + 1] : count, widths[starts[i]] ?? 0) }
    }

    package static func slice(_ source: [LoomTextRun], _ lower: Int, _ upper: Int) -> [LoomTextRun] {
        var result: [LoomTextRun] = []
        var offset = 0
        for run in source {
            let units = Array(run.text.utf16)
            let from = max(lower - offset, 0), to = min(upper - offset, units.count)
            if from < to { result.append(LoomTextRun(text: String(decoding: units[from..<to], as: UTF16.self), style: run.style)) }
            offset += units.count
        }
        return result
    }

    private static func isWhitespace(_ units: [UInt16], _ index: Int) -> Bool {
        Unicode.Scalar(units[index]).map(\.properties.isWhitespace) ?? false
    }

    public var containsRightToLeft: Bool {
        stride(from: 3, to: runs.count, by: 5).contains { runs[$0] & 1 == 1 }
    }

    public func offset(at index: Int) -> CGFloat { carets(at: index).primary }

    package func carets(at index: Int) -> LoomTextCarets {
        let first = Int(native.start), end = first + Int(native.length)
        let i = min(max(index, first), end)
        let next = clusterStart(atOrAfter: i).map { edge(ofClusterAt: $0, leading: true) } ?? (rightToLeft ? 0 : width)
        guard i > first, let before = clusterStart(containing: i - 1) else { return LoomTextCarets(primary: next, secondary: next) }
        let previous = edge(ofClusterAt: before, leading: false)
        return rightToLeft ? LoomTextCarets(primary: next, secondary: previous) : LoomTextCarets(primary: previous, secondary: next)
    }

    public func index(at point: CGPoint) -> Int {
        let first = Int(native.start), end = first + Int(native.length)
        for g in stride(from: 0, to: glyphs.count, by: 5) where glyphs[g + 2] > 0 {
            let x = CGFloat(glyphs[g]), advance = CGFloat(glyphs[g + 2])
            guard point.x >= x, point.x < x + advance else { continue }
            let start = Int(glyphs[g + 3])
            let after = clusterStart(atOrAfter: start + 1) ?? max(start + 1, end - hardBreak)
            let span = extent(ofClusterAt: start)
            let leftHalf = point.x < (span.lower + span.upper) / 2
            return leftHalf == isRightToLeft(glyph: g / 5) ? after : start
        }
        return (point.x < 0) == rightToLeft ? end : first
    }

    private var hardBreak: Int {
        guard let last = source.last?.text.last, last.isNewline else { return 0 }
        return last.utf16.count
    }

    private func clusterStart(containing index: Int) -> Int? {
        var found: Int?
        for g in stride(from: 3, to: glyphs.count, by: 5) {
            let start = Int(glyphs[g])
            if start <= index, start > found ?? Int.min { found = start }
        }
        return found
    }

    private func clusterStart(atOrAfter index: Int) -> Int? {
        var found: Int?
        for g in stride(from: 3, to: glyphs.count, by: 5) {
            let start = Int(glyphs[g])
            if start >= index, start < found ?? Int.max { found = start }
        }
        return found
    }

    private func extent(ofClusterAt start: Int) -> LoomTextExtent {
        var lower = CGFloat.greatestFiniteMagnitude, upper = -CGFloat.greatestFiniteMagnitude
        for g in stride(from: 0, to: glyphs.count, by: 5) where Int(glyphs[g + 3]) == start {
            lower = min(lower, CGFloat(glyphs[g]))
            upper = max(upper, CGFloat(glyphs[g] + glyphs[g + 2]))
        }
        return LoomTextExtent(lower: lower, upper: upper)
    }

    private func edge(ofClusterAt start: Int, leading: Bool) -> CGFloat {
        let span = extent(ofClusterAt: start)
        var g = 0
        while g < glyphs.count, Int(glyphs[g + 3]) != start { g += 5 }
        return leading == isRightToLeft(glyph: g / 5) ? span.upper : span.lower
    }

    private func isRightToLeft(glyph: Int) -> Bool {
        var remaining = glyph
        for r in stride(from: 0, to: runs.count, by: 5) {
            let count = Int(runs[r + 2])
            if remaining < count { return runs[r + 3] & 1 == 1 }
            remaining -= count
        }
        return rightToLeft
    }

    package func glyphExtent(from start: Int, to end: Int) -> LoomTextExtent? {
        var extent: LoomTextExtent?
        for g in stride(from: 0, to: glyphs.count, by: 5) {
            let index = Int(glyphs[g + 3])
            guard index >= start, index < end else { continue }
            let lo = CGFloat(glyphs[g]), hi = CGFloat(glyphs[g] + glyphs[g + 2])
            extent = extent.map { LoomTextExtent(lower: min($0.lower, lo), upper: max($0.upper, hi)) } ?? LoomTextExtent(lower: lo, upper: hi)
        }
        return extent
    }

    package var imageBounds: CGRect? {
        var out = CGRect.null
        for run in 0..<runs.count / 5 {
            let b = try! native.imageBounds(Int32(run), 0, 0)
            guard b.count == 4 else { continue }
            out = out.union(CGRect(x: CGFloat(b[0]), y: -CGFloat(b[1] + b[3]), width: CGFloat(b[2]), height: CGFloat(b[3])))
        }
        return out.isNull ? nil : out
    }

    public func draw(in ctx: LoomGraphicsContext) {
        for run in 0..<runs.count / 5 {
            let tag = Int(runs[run * 5 + 4])
            let color: LoomCGColor?
            switch tag < inks.count ? inks[tag] : .none {
            case .none: color = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            case .context: color = nil
            case let .color(ink):
                if ink.alpha == 0 { continue }
                color = ink
            }
            ctx.drawGlyphs(of: native, run: run, start: 0, count: 0, color: color)
        }
        ctx.textPosition.x += width
    }

    package func draw(in ctx: LoomGraphicsContext, inks colors: [LoomCGColor]) {
        for run in 0..<runs.count / 5 {
            let color = ink(Int(runs[run * 5 + 4]), colors)
            if let color, color.alpha == 0 { continue }
            ctx.drawGlyphs(of: native, run: run, start: 0, count: 0, color: color)
        }
        ctx.textPosition.x += width
    }

    package func drawUnderlines(at o: CGPoint, color: LoomCGColor, inks colors: [LoomCGColor], in ctx: LoomGraphicsContext) {
        for r in stride(from: 0, to: runs.count, by: 5) {
            let tag = Int(runs[r + 4])
            guard tag < source.count, source[tag].style.underline else { continue }
            let start = Int(runs[r])
            let lower = floor(offset(at: start)), upper = ceil(offset(at: start + Int(runs[r + 1])))
            ctx.setFillColor(ink(tag, colors) ?? color)
            ctx.fill(CGRect(x: o.x + min(lower, upper), y: o.y + 1, width: abs(upper - lower), height: 1))
        }
        ctx.setFillColor(color)
    }

    private func ink(_ tag: Int, _ colors: [LoomCGColor]) -> LoomCGColor? {
        if tag < source.count, let i = source[tag].style.inkIndex, i < colors.count { return colors[i] }
        if tag < inks.count, case let .color(ink) = inks[tag] { return ink }
        return nil
    }
}
#endif
