import CLoomBridge
import Foundation

enum LoomLinkScanner {
    static func ranges(in units: [UInt16]) -> [NSRange] {
        guard units.contains(where: { $0 == 46 || $0 == 58 || $0 == 64 }) else { return [] }
        var room = 4 + units.count / 64
        while true {
            var answer = [UInt32](repeating: 0, count: 1 + room * 2)
            guard loom_text_links(units, units.count, &answer, answer.count) == LOOM_BRIDGE_DONE else { return [] }
            let count = Int(answer[0])
            if count <= room {
                return (0 ..< count).map { NSRange(Int(answer[1 + $0 * 2]) ..< Int(answer[2 + $0 * 2])) }
            }
            room = count
        }
    }

    static func hasCompleteLinkTail(_ units: [UInt16], in range: Range<Int>) -> Bool {
        loom_text_has_complete_link_tail(units, units.count, range.lowerBound, range.upperBound)
    }
}
