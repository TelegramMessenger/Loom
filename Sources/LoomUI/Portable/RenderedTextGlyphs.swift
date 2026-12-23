import Foundation

struct LoomFindGlyph {
    let range: NSRange
    let rect: CGRect
    let line: Int
}

struct LoomFindGlyphGroup {
    private var glyphs: [LoomFindGlyph] = []
    private var inSourceOrder = true

    mutating func append(_ glyph: LoomFindGlyph) {
        if let last = glyphs.last, last.range.location > glyph.range.location || NSMaxRange(last.range) > NSMaxRange(glyph.range) {
            inSourceOrder = false
        }
        glyphs.append(glyph)
    }

    func forEachSegment(_ visit: (NSRange, LoomFindGlyphGroup) -> Void) {
        guard let first = glyphs.first else { return }
        var available = IndexSet()
        var span = first.range
        for glyph in glyphs.dropFirst() {
            if glyph.range.location > NSMaxRange(span) || NSMaxRange(glyph.range) < span.location {
                available.insert(integersIn: span.location..<NSMaxRange(span))
                span = glyph.range
            } else {
                span = NSUnionRange(span, glyph.range)
            }
        }
        if available.isEmpty {
            visit(span, self)
            return
        }
        available.insert(integersIn: span.location..<NSMaxRange(span))
        let ranges = Array(available.rangeView)
        var grouped = Array(repeating: LoomFindGlyphGroup(), count: ranges.count)
        for glyph in glyphs {
            var lower = 0, upper = ranges.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if ranges[middle].upperBound <= glyph.range.location { lower = middle + 1 } else { upper = middle }
            }
            if grouped.indices.contains(lower) { grouped[lower].append(glyph) }
        }
        for (index, range) in ranges.enumerated() {
            let sourceRange = NSRange(location: range.lowerBound, length: range.count)
            visit(sourceRange, grouped[index])
        }
    }

    func rects(in range: NSRange) -> [CGRect] {
        let glyphs = visibleGlyphs(in: range).sorted { $0.line == $1.line ? $0.rect.minX < $1.rect.minX : $0.line < $1.line }
        var result: [CGRect] = []
        var previousLine: Int?
        for glyph in glyphs {
            if previousLine == glyph.line, let last = result.last, glyph.rect.minX <= last.maxX + 0.5 {
                result[result.count - 1] = last.union(glyph.rect)
            } else {
                result.append(glyph.rect)
            }
            previousLine = glyph.line
        }
        return result
    }

    func visibleGlyphs(in range: NSRange) -> [LoomFindGlyph] {
        guard range.length > 0 else { return [] }
        guard inSourceOrder else {
            return glyphs.filter { NSIntersectionRange($0.range, range).length > 0 && $0.rect.width > 0 }
        }
        var lower = 0
        var upper = glyphs.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if NSMaxRange(glyphs[middle].range) <= range.location {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        let end = NSMaxRange(range)
        return glyphs[lower...].prefix { $0.range.location < end }.filter { $0.rect.width > 0 }
    }
}
