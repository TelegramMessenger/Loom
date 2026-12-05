import CoreText
import Foundation

typealias LoomNativeTextLine = CTLine

struct LoomTextLine {
    let ct: LoomNativeTextLine

    init(_ ct: LoomNativeTextLine) { self.ct = ct }

    var range: NSRange {
        let r = CTLineGetStringRange(ct)
        return NSRange(location: r.location, length: r.length)
    }

    var width: CGFloat { CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil)) }

    var metrics: LoomTextLineMetrics {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(ct, &ascent, &descent, &leading)
        return LoomTextLineMetrics(width: CGFloat(width), ascent: ascent, descent: descent, leading: leading)
    }

    var trailingWhitespaceWidth: CGFloat { CGFloat(CTLineGetTrailingWhitespaceWidth(ct)) }

    var glyphCount: Int { CTLineGetGlyphCount(ct) }

    var isLeftToRight: Bool {
        for run in CTLineGetGlyphRuns(ct) as? [CTRun] ?? [] {
            let status = CTRunGetStatus(run)
            if status.contains(.rightToLeft) || status.contains(.nonMonotonic) { return false }
        }
        return true
    }

    func offset(at index: Int) -> CGFloat { CTLineGetOffsetForStringIndex(ct, index, nil) }

    func index(at point: CGPoint) -> Int { CTLineGetStringIndexForPosition(ct, point) }

    func carets(at index: Int) -> LoomTextCarets {
        var secondary: CGFloat = 0
        let primary = CTLineGetOffsetForStringIndex(ct, index, &secondary)
        return LoomTextCarets(primary: primary, secondary: secondary)
    }

    func glyphExtent(from start: Int, to end: Int) -> LoomTextExtent? {
        var extent: LoomTextExtent?
        for run in CTLineGetGlyphRuns(ct) as! [CTRun] {
            let runRange = CTRunGetStringRange(run)
            let count = CTRunGetGlyphCount(run)
            guard count > 0, runRange.location < end, runRange.location + runRange.length > start else { continue }
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            CTRunGetAdvances(run, CFRange(location: 0, length: count), &advances)
            for g in 0..<count where indices[g] >= start && indices[g] < end {
                let lo = positions[g].x, hi = positions[g].x + advances[g].width
                extent = extent.map { LoomTextExtent(lower: min($0.lower, lo), upper: max($0.upper, hi)) } ?? LoomTextExtent(lower: lo, upper: hi)
            }
        }
        return extent
    }
}

struct LoomTextExtent {
    var lower: CGFloat
    var upper: CGFloat
}

struct LoomTextCarets {
    var primary: CGFloat
    var secondary: CGFloat
}

struct LoomTextLineMetrics {
    var width: CGFloat
    var ascent: CGFloat
    var descent: CGFloat
    var leading: CGFloat
}

struct LoomTextLines: RandomAccessCollection {
    let base: [LoomNativeTextLine]
    var startIndex: Int { 0 }
    var endIndex: Int { base.count }
    subscript(i: Int) -> LoomTextLine { LoomTextLine(base[i]) }
}

extension TextBox {
    var textLines: LoomTextLines { LoomTextLines(base: lines) }
}
