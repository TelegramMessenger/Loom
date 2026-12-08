#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry

extension TextBox {
    package func drawLegacyStrikes(color: LoomCGColor, in ctx: LoomCGContext) {
        let colors = inkColors
        for (line, o) in zip(textLines, origins) {
            let lineRange = line.range
            for strike in legacyStrikes {
                let range = NSIntersectionRange(strike.range, lineRange)
                guard range.length > 0 else { continue }
                let lower = floor(line.offset(at: range.location))
                var upper = ceil(line.offset(at: min(NSMaxRange(range), NSMaxRange(lineRange))))
                if lower > 0, upper == 0 {
                    upper = ceil(line.width - line.trailingWhitespaceWidth)
                }
                if lower == 0, !NSLocationInRange(line.index(at: CGPoint(x: lower, y: 0)), range) { continue }
                let fill = strike.ink.flatMap { i in colors.flatMap { i < $0.count ? $0[i] : nil } } ?? strike.color ?? color
                ctx.setFillColor(fill)
                ctx.fill(CGRect(x: o.x + min(lower, upper), y: o.y - strike.cap / 2, width: abs(upper - lower), height: 1))
            }
        }
        ctx.setFillColor(color)
    }
}
#endif
