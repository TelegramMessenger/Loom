#if canImport(CoreText)
import CoreText
import Foundation

public typealias LoomNativeTextLine = CTLine

package struct LoomTextLines: RandomAccessCollection {
    package let base: [LoomNativeTextLine]
    package init(base: [LoomNativeTextLine]) { self.base = base }
    package init(_ base: [LoomNativeTextLine]) { self.base = base }
    package var startIndex: Int { 0 }
    package var endIndex: Int { base.count }
    package subscript(i: Int) -> LoomTextLine { LoomTextLine(base[i]) }
}

package struct LoomTextLine {
    package let ct: LoomNativeTextLine

    package init(_ ct: LoomNativeTextLine) { self.ct = ct }

    package var base: LoomNativeTextLine { ct }

    package func draw(in ctx: LoomCGContext) { CTLineDraw(ct, ctx) }

    package var range: NSRange {
        let r = CTLineGetStringRange(ct)
        return NSRange(location: r.location, length: r.length)
    }

    package var width: CGFloat { CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil)) }

    package var metrics: LoomTextLineMetrics {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(ct, &ascent, &descent, &leading)
        return LoomTextLineMetrics(width: CGFloat(width), ascent: ascent, descent: descent, leading: leading)
    }

    package var trailingWhitespaceWidth: CGFloat { CGFloat(CTLineGetTrailingWhitespaceWidth(ct)) }

    package var trimmedWidth: CGFloat { width - trailingWhitespaceWidth }

    package var glyphCount: Int { CTLineGetGlyphCount(ct) }

    package var isLeftToRight: Bool {
        for run in CTLineGetGlyphRuns(ct) as? [CTRun] ?? [] {
            let status = CTRunGetStatus(run)
            if status.contains(.rightToLeft) || status.contains(.nonMonotonic) { return false }
        }
        return true
    }

    package func offset(at index: Int) -> CGFloat { CTLineGetOffsetForStringIndex(ct, index, nil) }

    package func index(at point: CGPoint) -> Int { CTLineGetStringIndexForPosition(ct, point) }

    package func carets(at index: Int) -> LoomTextCarets {
        var secondary: CGFloat = 0
        let primary = CTLineGetOffsetForStringIndex(ct, index, &secondary)
        return LoomTextCarets(primary: primary, secondary: secondary)
    }

    package func glyphExtent(from start: Int, to end: Int) -> LoomTextExtent? {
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
#endif
