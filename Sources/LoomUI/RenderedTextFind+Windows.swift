#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension TextBox {
    func findGlyphs(revealed: Bool, color: LoomCGColor, budget: inout Int) -> [LoomFindGlyph] {
        var excluded = IndexSet()
        for range in emojis.map(\.range) + images.map(\.range) + (revealed ? [] : spoilers) {
            let clipped = NSIntersectionRange(range, NSRange(location: 0, length: string.length))
            if clipped.length > 0 { excluded.insert(integersIn: clipped.location..<NSMaxRange(clipped)) }
        }
        var result: [LoomFindGlyph] = []
        let count = min(lines.count, origins.count)
        for index in 0..<count where !(truncated && index == count - 1) {
            let line = lines[index], origin = origins[index], metrics = line.metrics
            guard line.glyphCount <= budget else { budget = -1; return result }
            budget -= line.glyphCount
            let lineRange = NSIntersectionRange(line.range, NSRange(location: 0, length: string.length))
            var at = lineRange.location
            while at < NSMaxRange(lineRange) {
                let range = string.rangeOfComposedCharacterSequence(at: at)
                at = max(at + 1, NSMaxRange(range))
                guard !excluded.intersects(integersIn: range.location..<NSMaxRange(range)), string.range(of: "\u{fffc}", range: range).location == NSNotFound,
                      let extent = line.glyphExtent(from: range.location, to: NSMaxRange(range)) else { continue }
                result.append(LoomFindGlyph(range: range, rect: CGRect(x: origin.x + extent.lower, y: origin.y - metrics.ascent, width: extent.upper - extent.lower, height: metrics.ascent + metrics.descent), line: index))
            }
        }
        return result
    }
}
#endif
