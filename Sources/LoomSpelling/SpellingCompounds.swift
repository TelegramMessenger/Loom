extension SpellingReader {
    struct Part {
        let start: Int
        let end: Int
        let set: UInt32
        let edges: UInt32
        let isPlain: Bool
        let forcesCapital: Bool
    }

    static let mostParts = 32

    func joins(_ word: [UInt16], capital: Bool) -> Bool {
        guard rules.joins, word.count >= 2 * rules.compoundLeast, word.count <= LoomSpellingDictionary.longestWord else { return false }
        var known: [Int: [Part]] = [:]
        checked = [:]
        if rules.compound != 0 || rules.compoundFirst != 0 || rules.compoundLast != 0, joined(word, from: 0, after: [], capital: capital, &known), !isReplaceable(word, 0 ..< word.count) { return true }
        return rules.patterns.contains { spend() && follows(word, $0, from: 0, part: 0, states: Self.closure($0, [0])) }
    }

    private func parts(_ word: [UInt16], _ start: Int, _ end: Int, _ place: Place, _ known: inout [Int: [Part]]) -> [Part] {
        let key = (start * 256 + end) * 4 + (place == .first ? 0 : place == .middle ? 1 : 2)
        if let found = known[key] { return found }
        let wanted = place == .first ? rules.compoundFirst : place == .middle ? rules.compoundMiddle : rules.compoundLast
        var result: [Part] = []
        _ = each(word[start ..< end]) { reading in
            let set = stem(reading)
            guard !has(set, rules.forbidden), !has(set, SpellingFlagSets.hidden), marks(reading, rules.compound) || marks(reading, wanted), fits(reading, place) else { return false }
            if place != .last, has(set, rules.compoundForbid) { return false }
            let edge = reading.suffix >= 0 ? rules.suffixes.affixes[reading.suffix].next : reading.prefix >= 0 ? rules.prefixes.affixes[reading.prefix].next : 0
            result.append(Part(start: start, end: end, set: set, edges: edge, isPlain: reading.prefix < 0 && reading.suffix < 0, forcesCapital: marks(reading, rules.forcesCapital)))
            return result.count >= 8
        }
        known[key] = result
        return result
    }

    private func joined(_ word: [UInt16], from start: Int, after earlier: [Part], capital: Bool, _ known: inout [Int: [Part]]) -> Bool {
        guard spend(), earlier.count < Self.mostParts else { return false }
        if let last = earlier.last, word.count - start >= rules.compoundLeast {
            for part in parts(word, start, word.count, .last, &known) where meets(word, last, part) && (capital || !part.forcesCapital) {
                if allows(word, earlier + [part]) { return true }
            }
        }
        var end = start + rules.compoundLeast
        while end + rules.compoundLeast <= word.count + (rules.simplifiesTriple ? 1 : 0), end <= word.count {
            for part in parts(word, start, end, earlier.isEmpty ? .first : .middle, &known) where earlier.last.map({ meets(word, $0, part) }) ?? true {
                if end < word.count, joined(word, from: end, after: earlier + [part], capital: capital, &known) { return true }
                if rules.simplifiesTriple, end - start > 1, word[end - 1] == word[end - 2], end - 1 > start, joined(word, from: end - 1, after: earlier + [part], capital: capital, &known) { return true }
                if isTired { return false }
            }
            end += 1
        }
        return false
    }

    private func meets(_ word: [UInt16], _ first: Part, _ second: Part) -> Bool {
        let overlaps = second.start < first.end
        if rules.forbidsRepeated, word[first.start ..< first.end] == word[second.start ..< second.end] { return false }
        if rules.forbidsCapitals {
            let edge = word[first.end - 1], next = word[second.start]
            if edge != 0x2D, next != 0x2D, rules.letters.isUpper(edge) || rules.letters.isUpper(next) { return false }
        }
        if rules.forbidsTriple, !overlaps {
            let edge = word[first.end - 1], next = word[second.start]
            if edge == next, first.end - 1 > first.start && word[first.end - 2] == edge || second.start + 1 < second.end && word[second.start + 1] == edge { return false }
        }
        if rules.forbidsReplaceable, isReplaceable(word, first.start ..< second.end) { return false }
        guard spend(1 + rules.seams.count / 16) else { return false }
        for seam in rules.seams where seam.joined.isEmpty {
            guard word[first.start ..< first.end].count >= seam.end.count, word[first.end - seam.end.count ..< first.end].elementsEqual(seam.end),
                  word[second.start ..< second.end].starts(with: seam.start) else { continue }
            if seam.isPlainStem, !first.isPlain { continue }
            if seam.endFlag != 0, !has(first.set, seam.endFlag), !has(first.edges, seam.endFlag) { continue }
            if seam.startFlag != 0, !has(second.set, seam.startFlag), !has(second.edges, seam.startFlag) { continue }
            return false
        }
        return true
    }

    private func allows(_ word: [UInt16], _ parts: [Part]) -> Bool {
        let count = parts.reduce(0) { $0 + (has($1.set, rules.compoundRoot) ? 2 : 1) }
        guard rules.compoundWords > 0, count > rules.compoundWords else { return true }
        return rules.syllables > 0 && word.reduce(0) { $0 + (rules.vowels.contains($1) ? 1 : 0) } <= rules.syllables
    }

    private func isReplaceable(_ word: [UInt16], _ range: Range<Int>) -> Bool {
        guard rules.forbidsReplaceable else { return false }
        if let known = checked[range] { return known }
        let answer = hasReplacement(Array(word[range]))
        checked[range] = answer
        return answer
    }

    private func hasReplacement(_ word: [UInt16]) -> Bool {
        rules.replacements.matches(in: word) { spend($0) }.contains { entry, start in
            spend() && look(SpellingReplacements.apply(entry, to: word, at: start)).answer == .known
        }
    }

    private static func closure(_ pattern: [SpellingRules.Step], _ states: Set<Int>) -> Set<Int> {
        var result = states, open = Array(states)
        while let state = open.popLast() {
            if state < pattern.count, pattern[state].isOptional, result.insert(state + 1).inserted { open.append(state + 1) }
        }
        return result
    }

    private func follows(_ word: [UInt16], _ pattern: [SpellingRules.Step], from start: Int, part: Int, states: Set<Int>) -> Bool {
        guard spend(4), part < Self.mostParts else { return false }
        var end = start + rules.compoundLeast
        while end <= word.count {
            var next: Set<Int> = []
            _ = each(word[start ..< end]) { reading in
                let set = stem(reading)
                guard reading.prefix < 0, reading.suffix < 0 || end == word.count, !has(set, rules.forbidden), !has(set, SpellingFlagSets.hidden) else { return false }
                for state in states where state < pattern.count && has(set, pattern[state].flag) {
                    next.insert(pattern[state].repeats ? state : state + 1)
                }
                return false
            }
            if !next.isEmpty {
                next = Self.closure(pattern, next)
                if end == word.count { return start > 0 && next.contains(pattern.count) }
                if follows(word, pattern, from: end, part: part + 1, states: next) { return true }
            }
            end += 1
        }
        return false
    }
}
