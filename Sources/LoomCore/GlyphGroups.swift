import Foundation

package struct LoomGlyphGroup: Equatable {
    package let location: Int
    package let glyphs: Range<Int>

    package init(location: Int, glyphs: Range<Int>) {
        self.location = location
        self.glyphs = glyphs
    }

    package static func ranges(of groups: [LoomGlyphGroup], runEnd: Int, in text: NSString) -> [NSRange] {
        let reversed = groups.count > 1 && groups[0].location > groups[1].location
        let ordered = groups.indices.dropFirst().allSatisfy { i in
            let a = groups[i - 1].location, b = groups[i].location
            return reversed ? a > b : a < b
        }
        let starts = ordered ? [] : groups.map(\.location).sorted()
        return groups.indices.map { index in
            let start = groups[index].location
            guard start >= 0, start < text.length else { return NSRange(location: start, length: 0) }
            let next: Int
            if ordered {
                let neighbor = reversed ? index - 1 : index + 1
                next = groups.indices.contains(neighbor) ? groups[neighbor].location : runEnd
            } else if starts.count <= 64 {
                next = starts.first { $0 > start } ?? runEnd
            } else {
                let upper = starts.upperBound(of: start)
                next = upper < starts.count ? starts[upper] : runEnd
            }
            let end = max(NSMaxRange(text.rangeOfComposedCharacterSequence(at: start)), min(next, runEnd))
            return NSRange(location: start, length: max(0, min(end, text.length) - start))
        }
    }
}

package struct LoomGlyphGroups: Sequence, IteratorProtocol {
    private let indices: [Int]
    private let text: NSString
    private var position = 0

    package init(_ indices: [Int], in text: NSString) {
        self.indices = indices
        self.text = text
    }

    package mutating func next() -> LoomGlyphGroup? {
        guard position < indices.count else { return nil }
        let first = position, index = indices[first]
        let character = index >= 0 && index < text.length ? text.rangeOfComposedCharacterSequence(at: index) : NSRange(location: index, length: 1)
        position += 1
        while position < indices.count, NSLocationInRange(indices[position], character) { position += 1 }
        return LoomGlyphGroup(location: character.location, glyphs: first ..< position)
    }
}

extension LoomLineExtent {
    package init(of glyphs: ArraySlice<LoomRunGlyph>) {
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        for glyph in glyphs {
            minX = min(minX, glyph.x)
            maxX = max(maxX, glyph.x + glyph.advance)
        }
        self.init(minX: minX, maxX: maxX)
    }
}
