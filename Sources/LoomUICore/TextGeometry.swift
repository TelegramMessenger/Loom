#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry

package enum LoomTextGeometry {
    package static let blockPad: CGFloat = 5
    package static let blockMerge: CGFloat = 40

    package static func rects(for ranges: [NSRange], lines: LoomTextLines, origins: [CGPoint], lineHeight: CGFloat) -> [CGRect] {
        var out: [CGRect] = []
        for i in 0..<lines.count {
            let line = lines[i]
            let lineRange = line.range
            let m = line.metrics
            let y = origins[i].y - lineHeight + 2
            let h = lineHeight + ceil(m.descent - m.leading)
            for sourceRange in ranges {
                let range = NSIntersectionRange(sourceRange, lineRange)
                guard range.length > 0 else { continue }
                let start = line.offset(at: range.location)
                let end = line.offset(at: NSMaxRange(range))
                out.append(CGRect(x: min(start, end) + origins[i].x, y: y, width: abs(end - start), height: h))
            }
        }
        return out
    }

    package static func embeddedRects(_ ranges: [NSRange], lines: LoomTextLines, origins: [CGPoint]) -> [CGRect?] {
        var out = [CGRect?](repeating: nil, count: ranges.count)
        for i in 0..<lines.count {
            let line = lines[i]
            let lineRange = line.range
            let m = line.metrics
            let ascent = m.ascent, descent = m.descent
            for (n, range) in ranges.enumerated() where out[n] == nil {
                let start = range.location, end = NSMaxRange(range)
                guard NSIntersectionRange(lineRange, range) == range else { continue }
                let leftCaret = line.carets(at: start)
                let rawLeft = leftCaret.primary
                var left = floor(leftCaret.secondary)
                var right = ceil(line.carets(at: end).secondary)
                if let extent = line.glyphExtent(from: start, to: end) {
                    left = floor(extent.lower)
                    right = ceil(extent.upper)
                }
                if lineRange.location != start, rawLeft == 0 { continue }
                guard abs(right - left) < 200 else { continue }
                var width = floor(abs(right - left))
                if Int(width) % 2 != 0 { width += 1 }
                let rect = CGRect(x: floor(min(left, right)) + 1, y: floor(descent - (ascent + descent)), width: width, height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
                out[n] = rect.offsetBy(dx: floor(origins[i].x), dy: origins[i].y)
            }
        }
        return out
    }

    package static func blockRects(_ range: NSRange, ascent: CGFloat, descent: CGFloat, lines: LoomTextLines, origins: [CGPoint]) -> [CGRect] {
        let height = floor(ascent + descent)
        let top = floor(ascent) - 2
        var rects: [CGRect] = []
        for (i, line) in lines.enumerated() {
            let r = line.range
            let lo = max(range.location, r.location), hi = min(NSMaxRange(range), r.location + r.length)
            guard lo < hi else { continue }
            let o = origins[i]
            let width = line.trimmedWidth
            let x0 = o.x + line.offset(at: lo)
            let x1 = min(o.x + line.offset(at: hi), o.x + width)
            rects.append(CGRect(x: x0, y: o.y - top, width: max(0, x1 - x0), height: height))
        }
        return blockShape(rects)
    }

    package static func blockShape(_ lines: [CGRect]) -> [CGRect] {
        var rects = lines
        guard !rects.isEmpty else { return [] }
        let order = rects.indices.sorted { rects[$0].width > rects[$1].width }
        for index in order {
            for j in [index - 1, index + 1] where j >= 0 && j < rects.count {
                if abs(rects[j].width - rects[index].width) < blockMerge {
                    rects[j].size.width = max(rects[j].width, rects[index].width)
                }
            }
        }
        return rects.map { rect in
            CGRect(x: rect.minX - blockPad, y: rect.minY + floor((rect.height - (rect.height + blockPad)) / 2), width: rect.width + blockPad * 2, height: rect.height + blockPad)
        }
    }

    package static func link(at p: CGPoint, in links: [(range: NSRange, target: String)], lines: LoomTextLines, origins: [CGPoint]) -> String? {
        for (line, o) in zip(lines, origins) {
            let m = line.metrics
            guard p.y >= o.y - m.ascent, p.y <= o.y + m.descent, p.x >= o.x, p.x <= o.x + m.width else { continue }
            let r = line.range
            for link in links {
                let lo = max(link.range.location, r.location), hi = min(link.range.location + link.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let x0 = o.x + line.offset(at: lo)
                let x1 = o.x + line.offset(at: hi)
                if p.x >= min(x0, x1), p.x <= max(x0, x1) { return link.target }
            }
        }
        return nil
    }
}
#endif
