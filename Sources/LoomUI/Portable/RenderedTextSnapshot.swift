import Foundation

public struct LoomRenderedTextID: Hashable {
    let generation: UUID
    let index: Int
}

public struct LoomRenderedTextSegment {
    public let id: LoomRenderedTextID
    public let text: String
    public let sourceRange: NSRange
}

public struct LoomRenderedTextMatch: Hashable {
    public let segmentID: LoomRenderedTextID
    public let range: NSRange

    init(segmentID: LoomRenderedTextID, range: NSRange) {
        self.segmentID = segmentID
        self.range = range
    }
}

public struct LoomRenderedTextSnapshot {
    public enum Omission: Hashable {
        case pendingUpdate
        case unrealizedContent
        case unsupportedContent
        case limitExceeded
    }

    public let generation: UUID
    public let segments: [LoomRenderedTextSegment]
    public let omissions: Set<Omission>
    public var isComplete: Bool { omissions.isEmpty }

    public func matches(_ query: String) -> [LoomRenderedTextMatch] {
        guard !query.isEmpty else { return [] }
        var matches: [LoomRenderedTextMatch] = []
        for segment in segments {
            let string = segment.text as NSString
            var start = 0
            while start < string.length {
                let range = string.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: string.length - start))
                guard range.location != NSNotFound, range.length > 0 else { break }
                matches.append(LoomRenderedTextMatch(segmentID: segment.id, range: range))
                start = NSMaxRange(range)
            }
        }
        return matches
    }
}
