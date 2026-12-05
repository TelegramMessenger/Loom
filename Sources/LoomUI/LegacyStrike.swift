import LoomPlatform

struct LoomLegacyStrike: Equatable {
    static let key = NSAttributedString.Key("LoomLegacyStrike")

    let range: NSRange
    let cap: CGFloat
    let ink: Int?
    let color: CGColor?

    static func cap(_ font: LoomFont) -> NSNumber {
        NSNumber(value: Double(LoomTextFont(font).capHeight))
    }

    static func extract(_ string: NSAttributedString, base: LoomFont) -> (NSAttributedString, [LoomLegacyStrike]) {
        let all = NSRange(location: 0, length: string.length)
        var found = false
        string.enumerateAttributes(in: all, options: []) { attributes, _, stop in
            if attributes[.strikethroughStyle] != nil || attributes[key] != nil {
                found = true
                stop.pointee = true
            }
        }
        guard found else { return (string, []) }
        let out = string.mutableCopy() as! NSMutableAttributedString
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard attributes[.strikethroughStyle] != nil || attributes[key] != nil else { return }
            out.removeAttribute(.strikethroughStyle, range: range)
            out.addAttribute(key, value: cap(attributes[.font] as? LoomFont ?? base), range: range)
        }
        var strikes: [LoomLegacyStrike] = []
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard let cap = attributes[key] as? NSNumber else { return }
            strikes.append(LoomLegacyStrike(range: range, cap: CGFloat(cap.doubleValue), ink: attributes[TextBox.inkKey] as? Int, color: color(attributes[.foregroundColor])))
        }
        return (out, strikes)
    }

    private static func color(_ value: Any?) -> CGColor? {
        guard let value else { return nil }
        if let value = value as? LoomColor { return value.cgColor }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID { return (value as! CGColor) }
        return nil
    }
}

extension TextBox {
    func drawLegacyStrikes(color: CGColor, in ctx: CGContext) {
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
