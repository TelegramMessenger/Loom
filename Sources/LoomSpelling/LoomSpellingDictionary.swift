public final class LoomSpellingDictionary: Sendable {
    static let longestWord = 128
    static let largestAffixFile = 16 << 20
    static let largestWordFile = 32 << 20

    let rules: SpellingRules
    let words: SpellingWords

    public var wordCount: Int { words.count }

    public init?(affixes: [UInt8], words source: [UInt8]) {
        guard affixes.count <= Self.largestAffixFile, source.count <= Self.largestWordFile, var rules = SpellingRules(affixes) else { return nil }
        var words = SpellingWords()
        var body = source[...], isFirst = true
        if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        while !body.isEmpty {
            let end = body.firstIndex { $0 == 0x0A || $0 == 0x0D } ?? body.endIndex
            let line = body[..<end]
            body = body[min(end + 1, body.endIndex)...]
            if line.isEmpty { continue }
            if isFirst {
                isFirst = false
                if line.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 || $0 == 0x20 || $0 == 0x09 }) || SpellingFlagSets.number(line) != nil && line.contains(0x23) { continue }
            }
            Self.add(line, &rules, &words)
        }
        words.index()
        rules.sets.finish()
        (self.rules, self.words) = (rules, words)
    }

    private static func add(_ line: ArraySlice<UInt8>, _ rules: inout SpellingRules, _ words: inout SpellingWords) {
        var at = line.startIndex, end = line.endIndex, slash: Int?
        while at < line.endIndex {
            let byte = line[at]
            if byte == 0x09 || byte == 0x20 && slash != nil {
                end = at
                break
            }
            if byte == 0x20 {
                let next: Int = line[at...].firstIndex { $0 != 0x20 } ?? line.endIndex
                if isField(line[next...]) {
                    end = at
                    break
                }
                at = next
                continue
            }
            if byte == 0x2F, slash == nil, at > line.startIndex, line[at - 1] != 0x5C { slash = at }
            at += 1
        }
        var text = line[..<(slash ?? end)]
        while text.last == 0x20 { text = text.dropLast() }
        let word = rules.word(text.contains(0x5C) ? ArraySlice(unescaped(text)) : text)
        guard !word.isEmpty, word.count <= longestWord else { return }
        let set = slash.map { rules.sets.set(line[($0 + 1) ..< end]) } ?? SpellingFlagSets.none
        words.append(word, set)
        for sound in line[end...].split(whereSeparator: { $0 == 0x20 || $0 == 0x09 }) where sound.starts(with: Array("ph:".utf8)) {
            learn(rules.encoding.letters(sound.dropFirst(3)), of: word, &rules)
        }
        let shape = rules.letters.shape(word)
        guard shape == .mixed || shape == .mixedTitle || shape == .upper && set != SpellingFlagSets.none, !rules.sets.contains(set, rules.forbidden) else { return }
        words.append(rules.letters.title(rules.letters.lower(word)), rules.sets.adding(SpellingFlagSets.hidden, to: set))
    }

    private static func learn(_ sound: [UInt16], of word: [UInt16], _ rules: inout SpellingRules) {
        guard !sound.isEmpty, rules.replacements.count < SpellingRules.largestTable else { return }
        let arrow = sound.indices.dropLast().first { sound[$0] == 0x2D && sound[$0 + 1] == 0x3E }
        if let arrow, arrow > 0 {
            rules.addReplacement(Array(sound[..<arrow]), Array(sound[(arrow + 2)...]))
        } else if sound.last == 0x2A, sound.count > 2, word.count > 1 {
            rules.addReplacement(Array(sound.dropLast(2)), Array(word.dropLast()))
        } else {
            rules.addReplacement(sound, word)
        }
    }

    private static func isField(_ rest: ArraySlice<UInt8>) -> Bool {
        guard rest.count > 3 else { return false }
        return rest[rest.startIndex + 2] == 0x3A && rest.prefix(2).allSatisfy { $0 >= 0x61 && $0 <= 0x7A }
    }

    private static func unescaped(_ text: ArraySlice<UInt8>) -> [UInt8] {
        var result: [UInt8] = []
        for byte in text {
            if byte == 0x2F, result.last == 0x5C { result.removeLast() }
            result.append(byte)
        }
        return result
    }
}
