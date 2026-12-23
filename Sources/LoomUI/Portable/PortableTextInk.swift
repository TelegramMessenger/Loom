#if LOOM_PORTABLE
import Foundation
import LoomCore

extension LoomHostTextLayout {
    static func supportsAttributes(of line: LoomShapedLine, vouchedKeys: Set<String>) -> Bool { true }
    static func supportsAttributes(of string: NSAttributedString, vouchedKeys: Set<String>) -> Bool { true }
}

extension LoomEmbeddedText {
    static func inkBounds(lines: [LoomShapedLine], origins: [CGPoint]) -> CGRect {
        zip(lines, origins).reduce(.null) { bounds, placed in
            let (line, origin) = placed
            let metrics = line.metrics
            guard metrics.inkWidth > 0 else { return bounds }
            return bounds.union(CGRect(x: origin.x, y: origin.y - metrics.ascent, width: metrics.inkWidth, height: metrics.ascent + metrics.descent))
        }
    }
}
#endif
