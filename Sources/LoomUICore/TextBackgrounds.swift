#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry

extension TextBox {
    package func drawBackgrounds(in ctx: LoomCGContext) {
        var blocks: [(range: NSRange, color: LoomCGColor, ascent: CGFloat, descent: CGFloat)] = []
        for bg in backgrounds {
            if bg.block {
                if let i = blocks.firstIndex(where: { $0.color == bg.color && NSMaxRange($0.range) == bg.range.location }) {
                    blocks[i].range.length += bg.range.length
                    blocks[i].ascent = max(blocks[i].ascent, bg.ascent)
                    blocks[i].descent = max(blocks[i].descent, bg.descent)
                } else {
                    blocks.append((bg.range, bg.color, bg.ascent, bg.descent))
                }
                continue
            }
            ctx.setFillColor(bg.color)
            for (i, line) in textLines.enumerated() {
                let r = line.range
                let lo = max(bg.range.location, r.location), hi = min(bg.range.location + bg.range.length, r.location + r.length)
                guard lo < hi else { continue }
                let o = origins[i]
                if bg.badge {
                    let m = line.metrics
                    let x0 = o.x + line.offset(at: lo)
                    let x1 = o.x + line.offset(at: hi) + (hi == NSMaxRange(bg.range) ? TextBox.badgeTrail : 0)
                    let lineHeight = m.ascent + m.descent + m.leading + TextBox.badgeGrow
                    let glyphCenter = o.y - (bg.ascent - bg.descent) / 2
                    let rect = CGRect(x: x0, y: glyphCenter - lineHeight / 2, width: x1 - x0, height: lineHeight)
                    ctx.addPath(LoomCGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
                    ctx.fillPath()
                    continue
                }
                let x0 = o.x + line.offset(at: lo) - (lo == bg.range.location ? bg.pad : 0)
                let x1 = o.x + line.offset(at: hi)
                let rect = CGRect(x: max(0, x0), y: o.y - bg.ascent - 1, width: x1 - max(0, x0), height: bg.ascent + bg.descent + 2)
                ctx.addPath(LoomCGPath(roundedRect: rect, cornerWidth: min(4, rect.height / 2), cornerHeight: min(4, rect.height / 2), transform: nil))
                ctx.fillPath()
            }
        }
        for block in blocks {
            let rects = blockRects(block.range, ascent: block.ascent, descent: block.descent)
            TextBox.fillBlock(rects, color: block.color, in: ctx)
        }
    }

    package static func fillBlock(_ rects: [CGRect], color: LoomCGColor, in ctx: LoomCGContext) {
        guard !rects.isEmpty else { return }
        let outer = rects.count == 1 ? rects[0].height / 2 : 10
        let clear = LoomCGColor(gray: 0, alpha: 0)
        func full(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let dx: CGFloat = corner % 2 == 0 ? 0 : -r, dy: CGFloat = corner < 2 ? 0 : -r
            ctx.clear(CGRect(x: p.x + dx, y: p.y + dy, width: r, height: r))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: CGRect(x: p.x + dx * 2, y: p.y + dy * 2, width: r * 2, height: r * 2))
        }
        func joint(_ p: CGPoint, _ corner: Int, _ r: CGFloat) {
            let left = corner % 2 == 0, upper = corner < 2
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: left ? p.x - r : p.x, y: upper ? p.y : p.y - r, width: r, height: r))
            ctx.setFillColor(clear)
            ctx.fillEllipse(in: CGRect(x: left ? p.x - r * 2 : p.x, y: upper ? p.y : p.y - r * 2, width: r * 2, height: r * 2))
        }
        ctx.saveGState()
        ctx.clip(to: rects.dropFirst().reduce(rects[0]) { $0.union($1) })
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setBlendMode(.copy)
        ctx.setFillColor(color)
        for rect in rects { ctx.fill(rect) }
        for i in rects.indices {
            let rect = rects[i]
            let previous: CGRect? = i > 0 ? rects[i - 1] : nil
            let next: CGRect? = i + 1 < rects.count ? rects[i + 1] : nil
            func gap(_ a: CGRect?, _ b: CGRect?) -> CGFloat {
                guard let a, let b else { return blockInnerRadius }
                return min(blockInnerRadius, floor((b.minY - a.maxY) / 2))
            }
            if let previous {
                if previous.contains(CGPoint(x: rect.minX, y: rect.minY)) {
                    if abs(rect.minX - previous.minX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: previous.maxY), 0, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                }
                if previous.contains(CGPoint(x: rect.maxX - 1, y: rect.minY)) {
                    if abs(rect.maxX - previous.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: previous.maxY), 1, next.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.minY), 0, outer)
                full(CGPoint(x: rect.maxX, y: rect.minY), 1, outer)
            }
            if let next {
                if next.contains(CGPoint(x: rect.minX, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.minX, y: next.minY), 2, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                }
                if next.contains(CGPoint(x: rect.maxX - 1, y: rect.maxY)) {
                    if abs(rect.maxX - next.maxX) >= blockInnerRadius { joint(CGPoint(x: rect.maxX, y: next.minY), 3, previous.map { _ in gap(previous, next) } ?? blockInnerRadius) }
                } else {
                    full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
                }
            } else {
                full(CGPoint(x: rect.minX, y: rect.maxY), 2, outer)
                full(CGPoint(x: rect.maxX, y: rect.maxY), 3, outer)
            }
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
#endif
