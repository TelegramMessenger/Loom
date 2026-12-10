#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry

extension TextBox {
    package func lineFrame(_ i: Int) -> CGRect {
        let line = textLines[i]
        let w = line.width - line.trailingWhitespaceWidth
        return CGRect(x: origins[i].x, y: origins[i].y, width: ceil(w), height: lineHeight)
    }

    package func selectionRects(_ selection: NSRange) -> [CGRect] {
        guard selection.location != NSNotFound, !lines.isEmpty else { return [] }
        var rest = selection
        var rects: [CGRect] = []
        for i in 0..<lines.count {
            let line = textLines[i]
            let r = line.range
            guard NSIntersectionRange(r, rest).length > 0 else { continue }
            let begin = rest.location
            let length = min(r.location + r.length - begin, rest.length)
            rest.length -= length
            rest.location += length
            let end = min(begin + length, r.location + r.length)
            let m = line.metrics
            let startOffset = line.offset(at: begin)
            var endOffset = line.offset(at: end)
            if begin < end {
                var index = end - 1
                while endOffset == 0 && index > 0 {
                    endOffset = line.offset(at: index)
                    index -= 1
                }
            }
            var rect = lineFrame(i)
            rect.size.width = endOffset - startOffset
            rect.origin.x = origins[i].x + startOffset
            rect.origin.y = rect.minY - rect.height + rect.height * 0.12
            rect.size.height += ceil(m.descent - m.leading)
            if let selectionX = hostDecoration?.selectionGeometry?.paintX {
                rect.origin.x = selectionX(i, rect.origin)
            }
            rects.append(rect)
        }
        return rects
    }

    package func drawSelection(_ selection: (range: NSRange, color: LoomCGColor)?, in ctx: LoomCGContext) {
        guard let selection else { return }
        let rects = selectionRects(selection.range)
        guard let height = rects.map(\.height).min() else { return }
        ctx.setFillColor(selection.color)
        ctx.addPath(LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height)))
        ctx.fillPath()
    }
}
#endif
