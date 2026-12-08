#if canImport(CoreText) || os(Windows)
import Foundation
import LoomCore
import LoomGeometry

package struct LoomQuoteRect {
    package var frame: CGRect
    package let quote: Int

    package init(frame: CGRect, quote: Int) {
        self.frame = frame
        self.quote = quote
    }
}

package struct LoomQuotedText {
    package let lines: [LoomNativeTextLine]
    package let origins: [CGPoint]
    package let width: CGFloat
    package let height: CGFloat
    package let truncated: Bool
    package let rects: [LoomQuoteRect]
    package let source: LoomNativeTextLine?
}

package enum LoomQuoteLayout {
    package static let radius: CGFloat = 3
    package static let bar: CGFloat = 3
    package static let gap: CGFloat = 20

    package static func lines(_ shaper: LoomTextShaper, length: Int, width: CGFloat, limit: Int, quotes: [(range: NSRange, quote: LoomQuote)], lineHeight: CGFloat, spacing: CGFloat, truncation: Int, ellipsis: LoomTextAttributes) -> LoomQuotedText {
        func quote(at index: Int) -> Int? {
            guard length > 0 else { return nil }
            let p = min(index, length - 1)
            return quotes.firstIndex { NSLocationInRange(p, $0.range) }
        }
        func quote(in range: NSRange) -> Int? {
            quotes.lastIndex { NSIntersectionRange($0.range, range).length > 0 }
        }
        var lines: [LoomNativeTextLine] = []
        var origins: [CGPoint] = []
        var rects: [LoomQuoteRect] = []
        var height: CGFloat = 0
        var maxW: CGFloat = 0
        var first = true
        var wasQuoted = false
        var truncated = false
        var source: LoomNativeTextLine?
        var start = 0
        while true {
            var breakInset: CGFloat = 0
            var offset: CGFloat = 0
            var additional: CGFloat = 0
            var quotedSpace: CGFloat?
            if let qi = quote(at: start) {
                let space = CGFloat(quotes[qi].quote.space)
                breakInset = space * 2 + gap
                offset = space * 2
                additional = breakInset
                if !wasQuoted { height += space + spacing }
                quotedSpace = space
                wasQuoted = true
            } else {
                wasQuoted = false
            }
            var originY = floor(height + lineHeight - spacing * 2)
            if !first { originY += spacing }
            let isLastAllowed = limit != Int.max && lines.count == limit - 1
            let breakWidth = width - breakInset
            let count: Int
            if isLastAllowed && start < length && breakWidth > 0 && breakWidth.isFinite {
                count = 1
            } else {
                count = shaper.breakCount(from: start, width: breakWidth)
            }
            if isLastAllowed && count > 0 {
                if first { first = false } else { height += spacing }
                let original = shaper.line(from: start, count: length - start)
                var measured = original.trimmedWidth
                var line = original
                if measured >= width {
                    source = original.nativeLine
                    let token = LoomTextShaper.line(LoomStyledText("\u{2026}", ellipsis))
                    line = original.truncated(to: width, LoomTextTruncation(code: truncation), token: token) ?? token
                    measured = line.trimmedWidth
                    truncated = true
                }
                let lineWidth = ceil(measured)
                height += lineHeight + spacing
                maxW = max(maxW, lineWidth + additional)
                lines.append(line.nativeLine)
                origins.append(CGPoint(x: offset, y: originY))
                break
            }
            guard count > 0 else {
                if !lines.isEmpty { height += spacing }
                break
            }
            if first { first = false } else { height += spacing }
            let line = shaper.line(from: start, count: count)
            let lineWidth = ceil(line.trimmedWidth)
            height += lineHeight
            maxW = max(maxW, lineWidth + additional)
            if let qi = quote(in: NSRange(location: start, length: count)) {
                let space = CGFloat(quotes[qi].quote.space) * 2
                rects.append(LoomQuoteRect(frame: CGRect(x: 0, y: originY - lineHeight, width: lineWidth + max(space + gap, additional), height: lineHeight + space), quote: qi))
            }
            lines.append(line.nativeLine)
            origins.append(CGPoint(x: offset, y: originY))
            start += count
            if let space = quotedSpace, start >= length || quote(at: start) == nil {
                height += space + space / 2
            }
        }
        if lines.isEmpty { height = lineHeight + spacing }
        return LoomQuotedText(lines: lines, origins: origins, width: maxW, height: height, truncated: truncated, rects: combine(rects), source: source)
    }

    package static func combine(_ rects: [LoomQuoteRect]) -> [LoomQuoteRect] {
        guard rects.count > 1 else { return rects }
        var result: [LoomQuoteRect] = []
        var big = rects[0]
        var maxW = big.frame.width
        for i in 1..<rects.count {
            let current = rects[i]
            if current.frame.intersects(big.frame) {
                big.frame = big.frame.union(current.frame)
                if i == rects.count - 1 { result.append(big) }
            } else {
                result.append(big)
                if i == rects.count - 1 { result.append(current) } else { big = current }
            }
            maxW = max(maxW, current.frame.width)
        }
        return result.map { LoomQuoteRect(frame: CGRect(origin: $0.frame.origin, size: CGSize(width: maxW, height: $0.frame.height)), quote: $0.quote) }
    }
}
#endif
