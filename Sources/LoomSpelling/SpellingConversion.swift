struct SpellingConversion: Sendable {
    private static let longest = 16

    private var table: [[UInt16]: [SpellingRules.Replacement]] = [:]
    private var lengths: [UInt16: Int] = [:]

    mutating func append(_ entry: SpellingRules.Replacement) {
        guard let first = entry.from.first, entry.from.count <= Self.longest, entry.to.count <= Self.longest, table[entry.from, default: []].count < 4 else { return }
        table[entry.from, default: []].append(entry)
        lengths[first] = max(lengths[first] ?? 0, entry.from.count)
    }

    func apply(_ word: [UInt16]) -> [UInt16] {
        guard !table.isEmpty else { return word }
        var result: [UInt16] = [], at = 0
        while at < word.count {
            let found = longest(word, at)
            result += found?.to ?? [word[at]]
            at += found?.from.count ?? 1
        }
        return result
    }

    private func longest(_ word: [UInt16], _ start: Int) -> SpellingRules.Replacement? {
        guard let most = lengths[word[start]] else { return nil }
        for length in stride(from: min(most, word.count - start), to: 0, by: -1) {
            let found = table[Array(word[start ..< start + length])]?.first { (!$0.atStart || start == 0) && (!$0.atEnd || start + length == word.count) }
            if let found { return found }
        }
        return nil
    }
}
