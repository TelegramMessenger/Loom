public struct LoomPassChild: Equatable, Sendable {
    public var live: Bool
    public var cachedItems: Range<Int>?
    public var cachedNatives: Range<Int>?

    public init(live: Bool, cachedItems: Range<Int>? = nil, cachedNatives: Range<Int>? = nil) {
        self.live = live
        self.cachedItems = cachedItems
        self.cachedNatives = cachedNatives
    }

    public var canSplice: Bool { !live && cachedItems != nil }
}

public enum LoomPassStep: Equatable, Sendable {
    case visit(Int)
    case splice(Int)
}

public enum LoomLayerPass {
    public static func targetsOnlyLivePaths(opacity: Float, delay: Double, flattened: Bool, projects: Bool, reorders: Bool, masked: Bool) -> Bool {
        opacity >= 1 && delay == 0 && !flattened && !projects && !reorders && !masked
    }

    public static func steps(_ children: [LoomPassChild], targeting: Bool) -> [LoomPassStep] {
        children.indices.map { index in
            targeting && children[index].canSplice ? .splice(index) : .visit(index)
        }
    }

    public static func liveAncestors(parents: [Int?], live: [Bool]) -> [Bool] {
        let count = min(parents.count, live.count)
        var marked = Array(repeating: false, count: count)
        for index in 0 ..< count where live[index] {
            var current: Int? = index
            while let node = current, node >= 0, node < count, !marked[node] {
                marked[node] = true
                current = parents[node]
            }
        }
        return marked
    }

    public static func shifted(_ range: Range<Int>, by delta: Int) -> Range<Int> {
        (range.lowerBound + delta) ..< (range.upperBound + delta)
    }

    public static func joined(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in ranges where !range.isEmpty {
            if let last = result.last, last.upperBound == range.lowerBound {
                result[result.count - 1] = last.lowerBound ..< range.upperBound
            } else {
                result.append(range)
            }
        }
        return result
    }

    public static func replaced<T>(_ source: [T], ranges: [Range<Int>], with replacements: [[T]]) -> [T]? {
        guard ranges.count == replacements.count else { return nil }
        var cursor = 0
        var output: [T] = []
        output.reserveCapacity(source.count)
        for (range, replacement) in zip(ranges, replacements) {
            guard range.lowerBound >= cursor, range.upperBound <= source.count, range.lowerBound <= range.upperBound else { return nil }
            output.append(contentsOf: source[cursor ..< range.lowerBound])
            output.append(contentsOf: replacement)
            cursor = range.upperBound
        }
        output.append(contentsOf: source[cursor...])
        return output
    }

    public static func spansAreContiguous(_ ranges: [Range<Int>]) -> Bool {
        var cursor = 0
        for range in ranges {
            guard range.lowerBound >= cursor, range.lowerBound <= range.upperBound else { return false }
            cursor = range.upperBound
        }
        return true
    }
}
