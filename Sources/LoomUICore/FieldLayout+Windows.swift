#if os(Windows)
import Foundation
import LoomGeometry

package struct LoomFieldLayout {
    package struct Row {
        package let start: Int
        package let end: Int
        package let lastCaret: Int
        package let line: LoomTextLine
        let base: Int

        package func x(at offset: Int) -> CGFloat { line.offset(at: offset - base) }
    }

    package let rows: [Row]
    package let lineHeight: CGFloat

    package init(_ text: String, style: LoomTextStyle, lineHeight: CGFloat, wrapping width: CGFloat? = nil) {
        self.lineHeight = lineHeight
        guard let width else {
            let units = text.utf16.map { $0 == 10 || $0 == 13 ? 32 : $0 }
            let line = LoomTextLine(String(decoding: units, as: UTF16.self), style: style)
            rows = [Row(start: 0, end: units.count, lastCaret: units.count, line: line, base: 0)]
            return
        }
        var rows: [Row] = []
        for paragraph in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let base = paragraph.startIndex.utf16Offset(in: text)
            let units = Array(paragraph.utf16)
            guard !units.isEmpty else {
                rows.append(Row(start: base, end: base, lastCaret: base, line: LoomTextLine("", style: style), base: base))
                continue
            }
            let shaper = LoomTextShaper(runs: [LoomTextRun(text: String(paragraph), style: style)])
            var start = 0
            while start < units.count {
                let end = min(start + max(1, shaper.breakCount(from: start, width: max(1, width))), units.count)
                var last = end
                if end < units.count {
                    while last > start, units[last - 1] == 32 || units[last - 1] == 9 { last -= 1 }
                    if last == end || last == start { last = end - 1 }
                    if last > start, UTF16.isTrailSurrogate(units[last]) { last -= 1 }
                }
                rows.append(Row(start: base + start, end: base + end, lastCaret: base + last, line: shaper.line(from: start, count: end - start), base: base))
                start = end
            }
        }
        self.rows = rows
    }

    package var size: CGSize {
        CGSize(width: rows.reduce(0) { max($0, $1.line.width) }, height: CGFloat(rows.count) * lineHeight)
    }

    package func row(of offset: Int) -> Int {
        rows.lastIndex { $0.start <= offset } ?? 0
    }

    package func caret(at offset: Int) -> CGRect {
        let row = row(of: offset)
        return CGRect(x: rows[row].x(at: offset), y: CGFloat(row) * lineHeight, width: 0, height: lineHeight)
    }

    package func offset(x: CGFloat, row: Int) -> Int {
        let row = rows[min(max(row, 0), rows.count - 1)]
        guard row.end > row.start else { return row.start }
        let found = row.line.index(at: CGPoint(x: x, y: 0)) + row.base
        return min(max(found, row.start), row.lastCaret)
    }

    package func offset(at point: CGPoint) -> Int {
        offset(x: point.x, row: Int(floor(point.y / lineHeight)))
    }

    package func rects(for range: NSRange) -> [CGRect] {
        guard range.length > 0 else { return [] }
        let end = range.location + range.length
        var rects: [CGRect] = []
        for (index, row) in rows.enumerated() where row.start < end && row.end >= range.location {
            let from = max(range.location, row.start), to = min(end, row.end)
            let a = row.x(at: from), b = row.x(at: to)
            let newline = end > row.end && (index + 1 == rows.count || rows[index + 1].start > row.end) ? lineHeight / 4 : 0
            let width = abs(b - a) + newline
            if width > 0 { rects.append(CGRect(x: min(a, b), y: CGFloat(index) * lineHeight, width: width, height: lineHeight)) }
        }
        return rects
    }
}
#endif
