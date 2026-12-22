import Foundation

struct LoomParagraphBlocks {
    private let blocks: [LoomParagraphBlock]
    private let areOrdered: Bool

    init(_ blocks: [LoomParagraphBlock]) {
        self.blocks = blocks
        areOrdered = blocks.allSatisfy { $0.range.length > 0 }
            && zip(blocks, blocks.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location }
    }

    subscript(index: Int) -> LoomParagraphBlock {
        blocks[index]
    }

    func block(at location: Int) -> LoomParagraphBlock? {
        guard areOrdered else { return blocks.first { NSLocationInRange(location, $0.range) } }
        let index = blocks.orderedFirstIndex { NSMaxRange($0.range) > location }
        return index < blocks.count && blocks[index].range.location <= location ? blocks[index] : nil
    }

    func lastIndex(intersecting range: NSRange) -> Int? {
        guard areOrdered else { return blocks.lastIndex { NSIntersectionRange($0.range, range).length > 0 } }
        let index = blocks.orderedFirstIndex { $0.range.location >= NSMaxRange(range) } - 1
        return index >= 0 && NSIntersectionRange(blocks[index].range, range).length > 0 ? index : nil
    }
}

extension Array {
    func orderedFirstIndex(where matches: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if matches(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
