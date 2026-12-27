import CLoomBridge
import Foundation

enum LoomLinkScanner {
    static func ranges(in units: [UInt16]) -> [NSRange] {
        var small = SIMD32<UInt32>(), ranges: [NSRange] = [], start = 0
        while start < units.count, units.count >= 32 || (units.count >= 4 && units.contains { $0 == 46 || $0 == 58 }) {
            let end = loom_text_link_batch(units, units.count, start, &small, small.scalarCount)
            var extra = [UInt32](repeating: 0, count: small[0] > 15 ? 1 + Int(small[0]) * 2 : 0)
            guard end > start, extra.isEmpty || loom_text_link_batch(units, end, start, &extra, extra.count) == end else { return [] }
            func at(_ i: Int) -> Int { Int(extra.isEmpty ? small[i] : extra[i]) }
            ranges.reserveCapacity(Int(small[0]))
            for i in 0 ..< Int(small[0]) { ranges.append(NSRange(at(1 + i * 2) ..< at(2 + i * 2))) }
            start = end
        }
        return ranges
    }

    static func hasCompleteLinkTail(_ units: [UInt16], in range: Range<Int>) -> Bool {
        loom_text_has_complete_link_tail(units, units.count, range.lowerBound, range.upperBound)
    }
}
