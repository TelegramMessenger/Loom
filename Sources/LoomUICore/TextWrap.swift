#if canImport(CoreText) || os(Windows)
import Foundation
import LoomGeometry
#if canImport(CoreText)
import LoomPlatform
#endif

extension LoomTextLine {
#if canImport(CoreText)
    package var nativeLine: LoomNativeTextLine { ct }
#else
    package var nativeLine: LoomNativeTextLine { self }
#endif
}

package struct LoomTextBaselines {
    package let lineHeight: CGFloat
    package let spacing: CGFloat
    private let cssBaseline: CGFloat?

    package init(cssLineHeight css: CGFloat?, lineHeight: CGFloat, spacing: CGFloat, font: LoomFont) {
        self.lineHeight = css ?? lineHeight
        self.spacing = css == nil ? spacing : 0
        cssBaseline = css.map { l in
            let metrics = LoomTextFont(font)
            let a = metrics.ascent, d = metrics.descent
            return (l - (a + d)) / 2 + a
        }
    }

    package func baseline(_ k: Int) -> CGFloat {
        if let cssBaseline { return ((CGFloat(k) * lineHeight + cssBaseline) * 2).rounded() / 2 }
        let before = k == 0 ? 0 : CGFloat(k) * lineHeight + CGFloat(k - 1) * spacing
        return floor(before + lineHeight - spacing * 2) + (k > 0 ? spacing : 0)
    }
}

package struct LoomWrappedText {
    package var lines: [LoomNativeTextLine] = []
    package var origins: [CGPoint] = []
    package var width: CGFloat = 0
    package var height: CGFloat = 0
    package var truncated = false
    package var truncationSource: LoomNativeTextLine?
}

package enum LoomTextWrap {
    package static func balancedWidth(_ shaper: LoomTextShaper, length: Int, width: CGFloat) -> CGFloat {
        func lines(_ w: CGFloat, stopAfter limit: Int) -> Int {
            var start = 0, n = 0
            while start < length && n <= limit {
                start += max(1, shaper.breakCount(from: start, width: w))
                n += 1
            }
            return n
        }
        let target = lines(width, stopAfter: .max)
        guard target > 1, width < .greatestFiniteMagnitude else { return width }
        var low: CGFloat = 1
        var high = width
        while high - low > 1 {
            let middle = floor((low + high) / 2)
            if lines(middle, stopAfter: target) > target { low = middle } else { high = middle }
        }
        return high
    }

    package static func wrap(_ shaper: LoomTextShaper, length: Int, width: CGFloat, limit: Int, firstLineIndent: CGFloat, balance: Bool,
                             truncation: LoomTextTruncation, baselines: LoomTextBaselines, token: (_ start: Int, _ lineWidth: CGFloat) -> LoomTextLine) -> LoomWrappedText {
        var out = LoomWrappedText()
        let breakWidth = balance && limit == Int.max ? balancedWidth(shaper, length: length, width: width) : width
        var start = 0
        while start < length {
            let indent = out.lines.isEmpty ? firstLineIndent : 0
            let lineWidth = breakWidth - indent
            var count = shaper.breakCount(from: start, width: lineWidth)
            if count <= 0 { count = 1 }
            var line = shaper.line(from: start, count: count)
            let isLast = out.lines.count + 1 == limit && start + count < length
            if isLast {
                let rest = shaper.line(from: start, count: length - start)
                line = rest.truncated(to: lineWidth, truncation, token: token(start, lineWidth)) ?? line
                out.truncated = true
                out.truncationSource = rest.nativeLine
            }
            let w = min(width, line.trimmedWidth)
            out.width = max(out.width, min(width, w + indent))
            out.lines.append(line.nativeLine)
            out.origins.append(CGPoint(x: indent, y: baselines.baseline(out.lines.count - 1)))
            out.height += baselines.lineHeight + baselines.spacing
            start += count
            if isLast || out.lines.count >= limit { break }
        }
        return out
    }

    package static func align(_ lines: [LoomNativeTextLine], origins: inout [CGPoint], width: CGFloat, center: Bool, rightToLeftOnly: Bool) {
        let lines = LoomTextLines(lines)
        for i in 0..<lines.count {
            let line = lines[i]
            if rightToLeftOnly && !line.containsRightToLeft { continue }
            let free = width - line.trimmedWidth - origins[i].x
            origins[i].x += center ? free / 2 : free
        }
    }
}
#endif
