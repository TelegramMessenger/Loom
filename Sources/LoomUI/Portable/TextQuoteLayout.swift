import Foundation
import LoomCore

struct TextQuoteLayout {
    static let gap: CGFloat = 20
    static let headerSpace: CGFloat = 20

    var lines: [LoomShapedLine] = []
    var origins: [CGPoint] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
    var truncated = false
    var boxes: [(frame: CGRect, quote: Int)] = []
    var source: LoomShapedLine?

    init(_ breaker: LoomLineBreaking, length: Int, width: CGFloat, limit: Int, quotes: [(range: NSRange, quote: LoomQuote)], headerWidths: [CGFloat?],
         lineHeight: CGFloat, spacing: CGFloat, lift: CGFloat, clips: Bool,
         fit: (Int, LoomShapedLine) -> (line: LoomShapedLine, truncated: Bool)) {
        func header(_ qi: Int) -> CGFloat { quotes[qi].quote.header == nil ? 0 : Self.headerSpace }
        func minimumWidth(_ qi: Int) -> CGFloat {
            guard quotes[qi].quote.header != nil, qi < headerWidths.count else { return 0 }
            return (headerWidths[qi] ?? 0) + CGFloat(quotes[qi].quote.space) * 2 + Self.gap
        }
        func quote(at index: Int) -> Int? {
            guard length > 0 else { return nil }
            let p = min(index, length - 1)
            return quotes.firstIndex { NSLocationInRange(p, $0.range) }
        }
        func quote(in range: NSRange) -> Int? {
            quotes.lastIndex { NSIntersectionRange($0.range, range).length > 0 }
        }
        var rects: [(frame: CGRect, quote: Int)] = []
        var maxW: CGFloat = 0
        var first = true
        var previousQuote: Int?
        var start = 0
        while true {
            var breakInset: CGFloat = 0
            var offset: CGFloat = 0
            var additional: CGFloat = 0
            var quotedSpace: CGFloat?
            let currentQuote = quote(at: start)
            let opens = currentQuote != previousQuote
            let isLastAllowed = limit != Int.max && lines.count == limit - 1
            if let qi = currentQuote {
                let space = CGFloat(quotes[qi].quote.space)
                breakInset = space * 2 + Self.gap
                offset = space * 2
                additional = breakInset
                if opens {
                    height += space + spacing + (isLastAllowed && !clips ? 0 : header(qi))
                }
                quotedSpace = space
            }
            previousQuote = currentQuote
            var originY = floor(height + lineHeight - spacing * 2) + lift
            if !first { originY += spacing }
            let breakWidth = width - breakInset
            let count: Int
            if isLastAllowed && !clips && start < length && breakWidth > 0 && breakWidth.isFinite {
                count = 1
            } else {
                count = breaker.suggestedCount(at: start, width: breakWidth)
            }
            if isLastAllowed && !clips && count > 0 {
                if first { first = false } else { height += spacing }
                let original = breaker.rest(at: start, offset: nil)
                let fitted = fit(start, original)
                let line = fitted.line
                if fitted.truncated {
                    source = original
                    truncated = true
                }
                let lineWidth = ceil(line.metrics.inkWidth)
                height += lineHeight + spacing
                maxW = max(maxW, lineWidth + additional)
                lines.append(line)
                origins.append(CGPoint(x: offset, y: originY))
                break
            }
            guard count > 0 else {
                if !lines.isEmpty { height += spacing }
                break
            }
            if first { first = false } else { height += spacing }
            let line = breaker.line(at: start, count: count, offset: nil)
            let lineWidth = ceil(line.metrics.inkWidth)
            height += lineHeight
            maxW = max(maxW, lineWidth + additional)
            if let qi = quote(in: NSRange(location: start, length: count)) {
                let space = CGFloat(quotes[qi].quote.space) * 2
                let top = opens ? header(qi) : 0
                let boxWidth = max(lineWidth + max(space + Self.gap, additional), minimumWidth(qi))
                maxW = max(maxW, boxWidth)
                rects.append((CGRect(x: 0, y: originY - lineHeight - top, width: boxWidth, height: lineHeight + space + top), qi))
            }
            lines.append(line)
            origins.append(CGPoint(x: offset, y: originY))
            start += count
            if let space = quotedSpace, start >= length || quote(at: start) != currentQuote {
                height += space + space / 2
            }
            if isLastAllowed {
                truncated = start < length
                break
            }
        }
        if lines.isEmpty { height = lineHeight + spacing }
        self.width = maxW
        boxes = Self.combine(rects)
    }

    static func combine(_ rects: [(frame: CGRect, quote: Int)]) -> [(frame: CGRect, quote: Int)] {
        guard rects.count > 1 else { return rects }
        var result: [(frame: CGRect, quote: Int)] = []
        var maxW: CGFloat = 0
        for current in rects {
            if result.last?.quote == current.quote {
                let index = result.count - 1
                result[index].frame = result[index].frame.union(current.frame)
            } else {
                result.append(current)
            }
            maxW = max(maxW, current.frame.width)
        }
        return result.map { (CGRect(origin: $0.frame.origin, size: CGSize(width: maxW, height: $0.frame.height)), $0.quote) }
    }
}

public struct LoomQuoteColors: Equatable, Hashable {
    public let main: LoomColor
    public let secondary: LoomColor?
    public let tertiary: LoomColor?

    public init(main: LoomColor, secondary: LoomColor? = nil, tertiary: LoomColor? = nil) {
        self.main = main
        self.secondary = secondary
        self.tertiary = tertiary
    }
}
