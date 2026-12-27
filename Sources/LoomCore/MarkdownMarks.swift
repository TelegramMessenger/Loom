struct LoomMarkdownLink {
    let open: Int
    let close: Int
    let target: Range<Int>
    let end: Int
}

struct LoomMarkdownCode {
    let open: Int
    let content: Range<Int>
    let end: Int

    static func spans<Unit: BinaryInteger>(in units: [Unit]) -> [LoomMarkdownCode] {
        let tick = Unit(UInt8(ascii: "`"))
        var runs: [Range<Int>] = []
        var longest = 0
        var i = 0
        while i < units.count {
            guard units[i] == tick else { i += 1; continue }
            let start = i
            while i < units.count, units[i] == tick { i += 1 }
            runs.append(start..<i)
            longest = max(longest, i - start)
        }
        guard runs.count > 1 else { return [] }
        var next = [Int](repeating: runs.count, count: longest + 1)
        var closers = [Int](repeating: runs.count, count: runs.count)
        for index in runs.indices.reversed() {
            let run = runs[index]
            closers[index] = next[LoomMarkdown.isEscaped(in: units, at: run.lowerBound) ? run.count - 1 : run.count]
            next[run.count] = index
        }
        var spans: [LoomMarkdownCode] = []
        var index = 0
        while index < runs.count {
            guard closers[index] < runs.count else { index += 1; continue }
            let close = runs[closers[index]]
            let start = runs[index].upperBound
            spans.append(LoomMarkdownCode(open: start - close.count, content: withoutPadding(start..<close.lowerBound, in: units), end: close.upperBound))
            index = closers[index] + 1
        }
        return spans
    }

    private static func withoutPadding<Unit: BinaryInteger>(_ range: Range<Int>, in units: [Unit]) -> Range<Int> {
        func isBlank(_ unit: Unit) -> Bool { unit == 32 || unit == 10 }
        guard isBlank(units[range.lowerBound]), isBlank(units[range.upperBound - 1]), units[range].contains(where: { !isBlank($0) }) else { return range }
        return (range.lowerBound + 1)..<(range.upperBound - 1)
    }
}

struct LoomMarkdownStars {
    let start: Int
    let length: Int
    let opens: Bool
    let closes: Bool
    private var closed = 0
    private var left: Int

    init(start: Int, length: Int, opens: Bool, closes: Bool) {
        self.start = start
        self.length = length
        self.opens = opens
        self.closes = closes
        left = length
    }

    static func marks(_ found: [LoomMarkdownStars], count: Int) -> [Int8] {
        var runs = found
        var marks = [Int8](repeating: 0, count: count)
        var openers: [Int] = []
        var searched = SIMD8<Int>(repeating: 0)
        for index in runs.indices {
            let run = runs[index]
            let kind = run.length % 3 + (run.opens ? 3 : 0)
            while run.closes, runs[index].left > 0 {
                guard let depth = openers.lastIndex(where: { $0 < searched[kind] || runs[$0].matches(run) }), openers[depth] >= searched[kind] else {
                    searched[kind] = index
                    break
                }
                let opener = openers[depth]
                let width = min(runs[opener].left, runs[index].left, 2)
                runs[opener].left -= width
                marks[runs[opener].start + runs[opener].closed + runs[opener].left] = Int8(width)
                marks[run.start + runs[index].closed] = -Int8(width)
                runs[index].left -= width
                runs[index].closed += width
                openers.removeSubrange((runs[opener].left == 0 ? depth : depth + 1)...)
            }
            if run.opens, runs[index].left > 0 { openers.append(index) }
        }
        return marks
    }

    private func matches(_ closer: LoomMarkdownStars) -> Bool {
        !(closes || closer.opens) || closer.length % 3 == 0 || (length + closer.length) % 3 != 0
    }
}

extension LoomMarkdown {
    static func isEscaped<Unit: BinaryInteger>(in units: [Unit], at index: Int) -> Bool {
        var slashes = 0
        while index > slashes, units[index - slashes - 1] == 92 { slashes += 1 }
        return slashes % 2 == 1
    }
}
