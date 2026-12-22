import AppKit
import CoreText
import LoomCore

extension ChartPalette {
    init(theme: LoomTheme) {
        self.init(
            isDark: theme.isDark,
            text: theme.color(nil, default: "text"),
            secondary: theme.color(nil, default: "secondary"),
            accent: theme.color(nil, default: "accent"),
            card: theme.color(nil, default: "card"),
            background: theme.color(nil, default: "background"),
            separator: theme.color(nil, default: "separator"),
            surface: theme.color(nil, default: "surface"),
            track: theme.color(nil, default: "track")
        )
    }

    func seriesColor(_ s: ChartSeries, index: Int, theme: LoomTheme) -> CGColor {
        seriesColor(
            s,
            index: index,
            resolvedDark: s.darkColor.flatMap { theme.colorOrNil($0) },
            resolvedLight: s.color.flatMap { theme.colorOrNil($0) }
        )
    }
}

final class ChartCoreTextRenderer: ChartTextRendering {
    func font(size: CGFloat, weight: LoomFontWeight, rounded: Bool) -> LoomFont {
        let base = LoomFont.systemFont(ofSize: size, weight: weight)
        if rounded, let f = base.loomRounded(size: size) {
            return f
        }
        return base
    }

    func measureWidth(_ text: String, size: CGFloat, weight: LoomFontWeight) -> CGFloat {
        let f = font(size: size, weight: weight, rounded: false)
        let line = LoomCoreTextBackend.line(text, font: f)
        return ceil(LoomTypesetter.lineWidth(line))
    }

    func label(
        _ text: String,
        size: CGFloat,
        weight: LoomFontWeight,
        color: LoomColor,
        scale: CGFloat,
        space: LoomColorSpace,
        currencyIcon: String,
        rounded: Bool
    ) -> (image: LoomPixelImage, size: CGSize)? {
        let f = font(size: size, weight: weight, rounded: rounded)
        let line = LoomCoreTextBackend.line(text, font: f, ink: color)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let iconLead: CGFloat = currencyIcon.isEmpty ? 0 : 11
        let ptW = ceil(rawW + iconLead + 2)
        let ptH = ceil(ascent + descent + 2)
        let pw = Int(ceil(ptW * scale))
        let ph = Int(ceil(ptH * scale))
        guard pw > 0, ph > 0, let bitmap = LoomBitmap(width: pw, height: ph, space: space) else { return nil }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setShouldAntialias(true)
        ctx.setShouldSmoothFonts(true)

        if !currencyIcon.isEmpty {
            ChartTextCache.drawCurrencyIcon(currencyIcon, in: ctx, origin: CGPoint(x: 0.5, y: (ptH - 8) * 0.5), color: color)
        }
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: iconLead + 0.5, y: ceil(ascent) + 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()

        guard let img = bitmap.makeImage() else { return nil }
        return (img, CGSize(width: ptW, height: ptH))
    }
}

extension ChartTextCache {
    static func draw(_ text: String, font: LoomFont, color: CGColor, in ctx: CGContext, at baseline: CGPoint) {
        draw(LoomCoreTextBackend.line(text, font: font, ink: color), in: ctx, at: baseline)
    }

    private static func draw(_ line: CTLine, in ctx: CGContext, at baseline: CGPoint) {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = baseline
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    static func drawCurrencyIcon(_ currency: String, in ctx: CGContext, origin: CGPoint, color: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        if currency == "TON" {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 1.0, y: 0.8))
            p.addLine(to: CGPoint(x: 7.0, y: 0.8))
            p.addQuadCurve(to: CGPoint(x: 7.6, y: 1.8), control: CGPoint(x: 7.8, y: 0.8))
            p.addLine(to: CGPoint(x: 4.3, y: 7.4))
            p.addQuadCurve(to: CGPoint(x: 3.7, y: 7.4), control: CGPoint(x: 4.0, y: 7.9))
            p.addLine(to: CGPoint(x: 0.4, y: 1.8))
            p.addQuadCurve(to: CGPoint(x: 1.0, y: 0.8), control: CGPoint(x: 0.2, y: 0.8))
            p.closeSubpath()
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1.1)
            ctx.setLineJoin(.round)
            ctx.addPath(p)
            ctx.strokePath()
            ctx.move(to: CGPoint(x: 4.0, y: 1.0))
            ctx.addLine(to: CGPoint(x: 4.0, y: 7.3))
            ctx.strokePath()
        } else if currency == "XTR" {
            let cx: CGFloat = 4.2
            let cy: CGFloat = 4.2
            let outer: CGFloat = 4.0
            let inner: CGFloat = 1.75
            let p = CGMutablePath()
            for i in 0..<10 {
                let r = i % 2 == 0 ? outer : inner
                let angle = -CGFloat.pi * 0.5 + CGFloat(i) * CGFloat.pi / 5.0
                let pt = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            ctx.setFillColor(LoomTheme.rgb(0xFFAA00))
            ctx.addPath(p)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }
}
