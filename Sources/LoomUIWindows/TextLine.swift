import Foundation
import LoomGeometry
import LoomGraphics
import LoomUICore

public enum LoomTextInk: Equatable {
    case none
    case context
    case color(LoomCGColor)
}

public struct LoomTextStyle: Equatable {
    public var font: LoomDirectWriteFont
    public var ink: LoomTextInk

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

public struct LoomTextLine {
    let native: TextLine
    private let runs: [Int32]
    private let glyphs: [Float]
    private let inks: [LoomTextInk]
    private let rightToLeft: Bool

    public init(_ text: String, style: LoomTextStyle) {
        self.init(runs: [LoomTextRun(text: text, style: style)])
    }

    public init(runs: [LoomTextRun]) {
        let layout = try! FontSystem.createTextLayout(runs.map(\.text).joined())!
        var start: Int32 = 0
        for (tag, run) in runs.enumerated() {
            let length = Int32(run.text.utf16.count)
            guard length > 0 else { continue }
            let font = run.style.font
            try! layout.addSpan(start, length, font.familyName, Float(font.pointSize), font.weight.directWrite, font.isItalic, font.monospacedDigits ? 1 : 0, 0, Int32(tag))
            start += length
        }
        native = try! layout.createLine(0, start)!
        self.runs = try! native.runs()
        glyphs = try! native.glyphs()
        inks = runs.map(\.style.ink)
        rightToLeft = native.isRightToLeft
    }

    public var range: NSRange { NSRange(location: Int(native.start), length: Int(native.length)) }

    public var width: CGFloat { CGFloat(native.width) }

    public var metrics: LoomTextLineMetrics {
        LoomTextLineMetrics(width: width, ascent: CGFloat(native.ascent), descent: CGFloat(native.descent), leading: CGFloat(native.leading))
    }

    public var trailingWhitespaceWidth: CGFloat { CGFloat(native.trailingWhitespaceWidth) }

    public var trimmedWidth: CGFloat { width - trailingWhitespaceWidth }

    public var glyphCount: Int { glyphs.count / 5 }

    public var isLeftToRight: Bool { !containsRightToLeft }

    public var containsRightToLeft: Bool {
        stride(from: 3, to: runs.count, by: 5).contains { runs[$0] & 1 == 1 }
    }

    public func offset(at index: Int) -> CGFloat { carets(at: index).primary }

    public func carets(at index: Int) -> LoomTextCarets {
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
            let after = clusterStart(atOrAfter: start + 1) ?? end
            let span = extent(ofClusterAt: start)
            let leftHalf = point.x < (span.lower + span.upper) / 2
            return leftHalf == isRightToLeft(glyph: g / 5) ? after : start
        }
        return (point.x < 0) == rightToLeft ? end : first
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

    public func glyphExtent(from start: Int, to end: Int) -> LoomTextExtent? {
        var extent: LoomTextExtent?
        for g in stride(from: 0, to: glyphs.count, by: 5) {
            let index = Int(glyphs[g + 3])
            guard index >= start, index < end else { continue }
            let lo = CGFloat(glyphs[g]), hi = CGFloat(glyphs[g] + glyphs[g + 2])
            extent = extent.map { LoomTextExtent(lower: min($0.lower, lo), upper: max($0.upper, hi)) } ?? LoomTextExtent(lower: lo, upper: hi)
        }
        return extent
    }

    public func draw(in ctx: LoomGraphicsContext) {
        for run in 0..<runs.count / 5 {
            let tag = Int(runs[run * 5 + 4])
            let color: LoomCGColor?
            switch tag < inks.count ? inks[tag] : .none {
            case .none: color = LoomCGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            case .context: color = nil
            case let .color(ink): color = ink
            }
            ctx.drawGlyphs(of: native, run: run, start: 0, count: 0, color: color)
        }
        ctx.textPosition.x += width
    }
}
