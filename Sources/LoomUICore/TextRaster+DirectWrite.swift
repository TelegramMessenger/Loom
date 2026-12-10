#if os(Windows)
import Foundation
import LoomGeometry

extension TextBox {
    package func draw(in ctx: LoomGraphicsContext, color: LoomCGColor, spoiler: SpoilerMode = .hidden) {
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
}
#endif
