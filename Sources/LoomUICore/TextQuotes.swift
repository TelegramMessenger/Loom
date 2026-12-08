#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry

extension TextBox {
    package func drawQuotes(in ctx: LoomCGContext) {
        let radius = LoomQuoteLayout.radius
        for q in quotes {
            let frame = q.frame
            ctx.setFillColor(q.color.copy(alpha: q.color.alpha * 0.1) ?? q.color)
            ctx.addPath(LoomCGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
            #if canImport(CoreText)
            if let icon = q.icon {
                let size = CGSize(width: CGFloat(icon.width) / imageScale, height: CGFloat(icon.height) / imageScale)
                let rect = CGRect(origin: CGPoint(x: frame.maxX - 4 - size.width, y: frame.minY + 4), size: size)
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
                ctx.clip(to: rect, mask: icon)
                ctx.setFillColor(q.color)
                ctx.fill(rect)
                ctx.restoreGState()
            }
            #endif
            ctx.saveGState()
            TextBox.drawQuoteBar(ctx, frame: frame, radius: radius, lineWidth: LoomQuoteLayout.bar, tint: q.color, secondary: q.secondary, tertiary: q.tertiary)
            ctx.restoreGState()
        }
    }

    package static func drawQuoteBar(_ ctx: LoomCGContext, frame: CGRect, radius: CGFloat, lineWidth: CGFloat, tint: LoomCGColor, secondary: LoomCGColor?, tertiary: LoomCGColor?) {
        let bar = CGRect(x: frame.minX, y: frame.minY, width: lineWidth, height: frame.height)
        ctx.move(to: CGPoint(x: bar.minX, y: bar.minY + radius))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.minY), tangent2End: CGPoint(x: bar.minX + radius, y: bar.minY), radius: radius)
        ctx.addLine(to: CGPoint(x: bar.minX + radius, y: bar.maxY))
        ctx.addArc(tangent1End: CGPoint(x: bar.minX, y: bar.maxY), tangent2End: CGPoint(x: bar.minX, y: bar.maxY - radius), radius: radius)
        ctx.closePath()
        ctx.clip()
        guard let secondary else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            return
        }
        let monochrome = abs(secondary.alpha - 0.2) < 0.001
        let dashHeight: CGFloat = tertiary != nil ? 6 : 9
        let dashOffset: CGFloat = tertiary != nil ? (monochrome ? -2 : 0) : (monochrome ? -4 : 5)
        if monochrome {
            ctx.setFillColor(tint.copy(alpha: tint.alpha * 0.2) ?? tint)
            ctx.fill(bar)
            ctx.setFillColor(tint)
        } else {
            ctx.setFillColor(tint)
            ctx.fill(bar)
            ctx.setFillColor(secondary)
        }
        func dashes() {
            ctx.translateBy(x: frame.minX, y: frame.minY + dashOffset)
            var offset: CGFloat = 0
            while offset < frame.height {
                ctx.move(to: CGPoint(x: 0, y: 3))
                ctx.addLine(to: CGPoint(x: lineWidth, y: 0))
                ctx.addLine(to: CGPoint(x: lineWidth, y: dashHeight))
                ctx.addLine(to: CGPoint(x: 0, y: dashHeight + 3))
                ctx.closePath()
                ctx.fillPath()
                ctx.translateBy(x: 0, y: 18)
                offset += 18
            }
        }
        ctx.saveGState()
        dashes()
        ctx.restoreGState()
        if let tertiary {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: dashHeight)
            ctx.setFillColor(monochrome ? (tint.copy(alpha: 0.4) ?? tint) : tertiary)
            dashes()
            ctx.restoreGState()
        }
    }
}
#endif
