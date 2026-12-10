#if os(Windows)
import Foundation
import LoomCore
import LoomGeometry

extension TextBox {
    package func draw(in ctx: LoomGraphicsContext, color: LoomCGColor, backingScale: CGFloat = 1, selection: (range: NSRange, color: LoomCGColor)? = nil, spoiler: SpoilerMode = .hidden) {
        drawSelection(selection, in: ctx)
        if !quotes.isEmpty { drawQuotes(in: ctx) }
        if !backgrounds.isEmpty { drawBackgrounds(in: ctx) }
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        ctx.textMatrix = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        for (line, o) in zip(lines, origins) {
            ctx.textPosition = o
            if let inkColors {
                line.draw(in: ctx, inks: inkColors)
            } else {
                line.draw(in: ctx)
            }
        }
        if !legacyStrikes.isEmpty { drawLegacyStrikes(color: color, in: ctx) }
        if underlined {
            let colors = inkColors ?? []
            for (line, o) in zip(lines, origins) { line.drawUnderlines(at: o, color: color, inks: colors, in: ctx) }
        }
        ctx.restoreGState()
    }

    package static func inkBounds(lines: [LoomTextLine], origins: [CGPoint]) -> CGRect {
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            if let bounds = line.imageBounds { out = out.union(bounds.offsetBy(dx: o.x, dy: o.y)) }
        }
        return out
    }

    package var singleInk: LoomCGColor?? { .none }

    package func attributed(_ range: NSRange) -> NSAttributedString? {
        guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let out = NSMutableAttributedString(string: string.substring(with: range))
        for link in links {
            let common = NSIntersectionRange(link.range, range)
            guard common.length > 0 else { continue }
            out.addAttribute(.link, value: link.target, range: NSRange(location: common.location - range.location, length: common.length))
        }
        return out
    }

    package func ink() -> CGRect? {
        guard backgrounds.isEmpty, images.isEmpty, spoilers.isEmpty, quotes.isEmpty else { return nil }
        let decorated = key.underline || key.strike || !key.spans.isNull || key.markdown == LoomRichMarkdown.mode
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            if let bounds = line.imageBounds { out = out.union(bounds.offsetBy(dx: o.x, dy: o.y)) }
            guard decorated else { continue }
            let m = line.metrics
            out = out.union(CGRect(x: o.x, y: o.y - m.ascent, width: m.width, height: m.ascent + m.descent))
        }
        return out.isNull ? .zero : out
    }
}
#endif
