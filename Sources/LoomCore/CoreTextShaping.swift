#if canImport(AppKit) && canImport(CoreText)
import CoreText
import Foundation

public typealias LoomShapedLine = CTLine
public typealias LoomLineTruncation = CTLineTruncationType

extension CTLine: LoomLineGeometry, LoomFlowLine {
    private var runs: [CTRun] { CTLineGetGlyphRuns(self) as! [CTRun] }

    public var flowWidth: CGFloat { LoomTypesetter.lineWidth(self) }
    public var flowsRightToLeft: Bool { containsRightToLeft }

    package var characterRange: NSRange {
        let range = CTLineGetStringRange(self)
        return NSRange(location: range.location, length: range.length)
    }

    package var metrics: LoomLineMetrics {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(self, &ascent, &descent, &leading)
        return LoomLineMetrics(width: CGFloat(width), trailingWhitespace: CGFloat(CTLineGetTrailingWhitespaceWidth(self)),
                               ascent: ascent, descent: descent, leading: leading)
    }

    package var startsRightToLeft: Bool {
        runs.first.map { CTRunGetStatus($0).contains(.rightToLeft) } ?? false
    }

    package var containsRightToLeft: Bool {
        runs.contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    package static let tokenKey = NSAttributedString.Key("LoomTruncationToken")

    package var mixesDirections: Bool {
        let runs = CTLineGetGlyphRuns(self)
        guard CFArrayGetCount(runs) > 1, let runs = runs as? [CTRun], let first = runs.first else { return false }
        let direction = CTRunGetStatus(first).contains(.rightToLeft)
        return runs.dropFirst().contains { CTRunGetStatus($0).contains(.rightToLeft) != direction }
    }

    package var runsLeftToRight: Bool {
        !runs.contains { !CTRunGetStatus($0).isDisjoint(with: [.rightToLeft, .nonMonotonic]) }
    }

    package var glyphCount: Int { CTLineGetGlyphCount(self) }

    package var directionRuns: [LoomLineRun] {
        runs.map { run in
            let range = CTRunGetStringRange(run)
            var extent: LoomLineExtent?
            if CTRunGetGlyphCount(run) > 0 {
                var origin = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &origin)
                let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                extent = LoomLineExtent(minX: origin.x, maxX: origin.x + width)
            }
            return LoomLineRun(range: NSRange(location: range.location, length: range.length), extent: extent,
                               isRightToLeft: CTRunGetStatus(run).contains(.rightToLeft),
                               isToken: (CTRunGetAttributes(run) as NSDictionary)[Self.tokenKey.rawValue as NSString] != nil)
        }
    }

    package var contextColorStart: Int? {
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if attributes.object(forKey: kCTForegroundColorFromContextAttributeName) != nil { return CTRunGetStringRange(run).location }
        }
        return nil
    }

    package func caret(at index: Int) -> LoomLineCaret {
        var secondary: CGFloat = 0
        let primary = CTLineGetOffsetForStringIndex(self, index, &secondary)
        return LoomLineCaret(primary: primary, secondary: secondary)
    }

    package func runEdge(at index: Int) -> CGFloat? {
        let runs = CTLineGetGlyphRuns(self) as NSArray
        var low = 0, high = runs.count
        while low < high {
            let middle = (low + high) / 2
            if CTRunGetStringRange(runs[middle] as! CTRun).location < index { low = middle + 1 } else { high = middle }
        }
        guard low < runs.count else { return nil }
        let run = runs[low] as! CTRun
        guard CTRunGetStringRange(run).location == index, run.placesGlyphsPlainly else { return nil }
        if low > 0 {
            let previous = runs[low - 1] as! CTRun
            let range = CTRunGetStringRange(previous)
            guard range.location + range.length == index, previous.placesGlyphsPlainly, !previous.kernsLastGlyph else { return nil }
        }
        var first: CFIndex = 0
        CTRunGetStringIndices(run, CFRange(location: 0, length: 1), &first)
        guard first == index else { return nil }
        var position = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
        return position.x
    }

    package func character(at point: CGPoint) -> Int {
        CTLineGetStringIndexForPosition(self, point)
    }

    package func pen(flush: CGFloat, width: CGFloat) -> CGFloat {
        CGFloat(CTLineGetPenOffsetForFlush(self, flush, Double(width)))
    }

    package func glyphExtent(of range: NSRange) -> LoomLineExtent? { glyphExtents(of: [range])[0] }

    package func glyphExtents(of ranges: [NSRange]) -> [LoomLineExtent?] {
        var extents = [LoomLineExtent?](repeating: nil, count: ranges.count)
        for run in runs {
            let runRange = CTRunGetStringRange(run)
            let count = CTRunGetGlyphCount(run)
            let touched = ranges.indices.filter { runRange.location < NSMaxRange(ranges[$0]) && runRange.location + runRange.length > ranges[$0].location }
            guard count > 0, !touched.isEmpty else { continue }
            let glyphs = CFRange(location: 0, length: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, glyphs, &indices)
            CTRunGetPositions(run, glyphs, &positions)
            CTRunGetAdvances(run, glyphs, &advances)
            for index in touched {
                for glyph in 0 ..< count where NSLocationInRange(indices[glyph], ranges[index]) {
                    let left = positions[glyph].x
                    let part = LoomLineExtent(minX: left, maxX: left + advances[glyph].width)
                    extents[index] = extents[index].map { $0.union(part) } ?? part
                }
            }
        }
        return extents
    }
}

private extension CTRun {
    var placesGlyphsPlainly: Bool {
        guard CTRunGetGlyphCount(self) > 0, CTRunGetStatus(self).isEmpty else { return false }
        return (CTRunGetAttributes(self) as NSDictionary)[CTLine.tokenKey.rawValue] == nil
    }

    var kernsLastGlyph: Bool {
        let attributes = CTRunGetAttributes(self) as NSDictionary
        guard attributes[kCTKernAttributeName] == nil, attributes[kCTTrackingAttributeName] == nil,
              let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { return true }
        let last = CFRange(location: CTRunGetGlyphCount(self) - 1, length: 1)
        var glyph = CGGlyph()
        var advance = CGSize.zero, nominal = CGSize.zero
        CTRunGetGlyphs(self, last, &glyph)
        CTRunGetAdvances(self, last, &advance)
        CTFontGetAdvancesForGlyphs(value as! CTFont, .horizontal, &glyph, &nominal, 1)
        return abs(advance.width - nominal.width) > 0.0001
    }
}

extension CTLine {
    package func draw(in context: CGContext, at origin: CGPoint) {
        context.textPosition = origin
        CTLineDraw(self, context)
    }

    package func clusters(in text: NSString) -> [LoomLineCluster] {
        var result: [LoomLineCluster] = []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let glyphs = CFRange(location: 0, length: 0)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetStringIndices(run, glyphs, &indices)
            CTRunGetPositions(run, glyphs, &positions)
            CTRunGetAdvances(run, glyphs, &advances)
            var glyph = 0
            while glyph < count {
                let index = indices[glyph]
                let cluster = index >= 0 && index < text.length ? text.rangeOfComposedCharacterSequence(at: index) : NSRange(location: index, length: 1)
                var extent = LoomLineExtent(minX: positions[glyph].x, maxX: positions[glyph].x + advances[glyph].width)
                glyph += 1
                while glyph < count, NSLocationInRange(indices[glyph], cluster) {
                    extent = extent.union(LoomLineExtent(minX: positions[glyph].x, maxX: positions[glyph].x + advances[glyph].width))
                    glyph += 1
                }
                result.append(LoomLineCluster(location: cluster.location, extent: extent))
            }
        }
        return result
    }
}

extension LoomTypesetter.Breaker: LoomLineBreaking, LoomFlowBreaking {
    public func line(at start: Int, count: Int) -> CTLine { line(at: start, count: count, offset: nil) }
    public func rest(at start: Int) -> CTLine { rest(at: start, offset: nil) }

    public func truncated(_ line: CTLine, maxWidth: CGFloat, reserve: CGFloat, truncation: CTLineTruncationType,
                          token: () -> CTLine) -> (line: CTLine, truncated: Bool) {
        LoomTypesetter.truncate(line, maxWidth: maxWidth, reserve: reserve, truncation: truncation, token: token)
    }
}

extension CTLine {
    package var glyphRuns: [CTRun] { runs }
}

extension CTRun: LoomGlyphRun {
    package var isRightToLeft: Bool { CTRunGetStatus(self).contains(.rightToLeft) }
    package var isToken: Bool { attributes[CTLine.tokenKey.rawValue as NSString] != nil }
    package var attributes: NSDictionary { CTRunGetAttributes(self) as NSDictionary }

    package var glyphs: [LoomRunGlyph] {
        let count = CTRunGetGlyphCount(self)
        guard count > 0 else { return [] }
        let all = CFRange(location: 0, length: 0)
        var indices = [CFIndex](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetStringIndices(self, all, &indices)
        CTRunGetPositions(self, all, &positions)
        CTRunGetAdvances(self, all, &advances)
        return (0 ..< count).map { LoomRunGlyph(index: indices[$0], x: positions[$0].x, advance: advances[$0].width) }
    }

    package func draw(in context: CGContext, at baseline: CGPoint, glyphs: Range<Int>? = nil) {
        context.textPosition = baseline
        CTRunDraw(self, context, CFRange(location: glyphs?.lowerBound ?? 0, length: glyphs?.count ?? 0))
    }
}
#endif
