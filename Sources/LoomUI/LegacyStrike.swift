import AppKit
import LoomCore

struct LoomLegacyStrike: Equatable {
    let range: NSRange
    let cap: CGFloat
    let ink: Int?
    let color: CGColor?

    static func cap(_ font: LoomFont) -> NSNumber {
        NSNumber(value: Double(CTFontGetCapHeight(font as CTFont)))
    }
}

extension TextBox {
    func drawLegacyStrikes(color: CGColor, in ctx: CGContext) {
        let colors = inkColors
        for (line, o) in zip(lines, origins) {
            let r = CTLineGetStringRange(line)
            let lineRange = NSRange(location: r.location, length: r.length)
            for strike in legacyStrikes {
                let range = NSIntersectionRange(strike.range, lineRange)
                guard range.length > 0 else { continue }
                let lower = floor(CTLineGetOffsetForStringIndex(line, range.location, nil))
                var upper = ceil(CTLineGetOffsetForStringIndex(line, min(NSMaxRange(range), NSMaxRange(lineRange)), nil))
                if lower > 0, upper == 0, CTLineGetOffsetForStringIndex(line, NSMaxRange(lineRange), nil) > 0 {
                    upper = ceil(LoomTypesetter.lineWidth(line))
                }
                if lower == 0, !NSLocationInRange(CTLineGetStringIndexForPosition(line, CGPoint(x: lower, y: 0)), range) { continue }
                let fill = strike.ink.flatMap { i in colors.flatMap { i < $0.count ? $0[i] : nil } } ?? strike.color ?? color
                ctx.setFillColor(fill)
                ctx.fill(CGRect(x: o.x + min(lower, upper), y: o.y - strike.cap / 2, width: abs(upper - lower), height: 1))
            }
        }
        ctx.setFillColor(color)
    }
}
