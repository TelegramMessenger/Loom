final class SpellingReader {
    enum Place { case alone, first, middle, last }
    enum Answer { case unknown, forbidden, known }

    struct Reading {
        let word: Int
        var prefix = -1
        var suffix = -1
        var inner = -1
    }

    static let effort = 200_000

    let rules: SpellingRules
    let words: SpellingWords
    private(set) var left = effort
    var checked: [Range<Int>: Bool] = [:]

    init(_ dictionary: LoomSpellingDictionary) { (rules, words) = (dictionary.rules, dictionary.words) }

    var isTired: Bool { left <= 0 }

    @discardableResult
    func spend(_ steps: Int = 1) -> Bool {
        left = max(0, left - steps)
        return left > 0
    }

    func rest() { left = Self.effort }

    func has(_ set: UInt32, _ flag: UInt16) -> Bool { rules.sets.contains(set, flag) }

    func stem(_ reading: Reading) -> UInt32 { words.flags(reading.word) }

    func marks(_ reading: Reading, _ flag: UInt16) -> Bool {
        guard flag != 0 else { return false }
        return has(stem(reading), flag) || marksAffix(reading, flag)
    }

    func marksAffix(_ reading: Reading, _ flag: UInt16) -> Bool {
        guard flag != 0 else { return false }
        return reading.prefix >= 0 && has(rules.prefixes.affixes[reading.prefix].next, flag)
            || reading.suffix >= 0 && has(rules.suffixes.affixes[reading.suffix].next, flag)
            || reading.inner >= 0 && has(rules.suffixes.affixes[reading.inner].next, flag)
    }

    func each(_ word: ArraySlice<UInt16>, _ found: (Reading) -> Bool) -> Bool {
        guard spend(1 + word.count / 8) else { return false }
        if words.each([], word, [], { found(Reading(word: $0)) }) { return true }
        if suffixed(word, by: [], found) { return true }
        return rules.prefixes.each(word) { length, group in
            guard spend(1 + word.count / 8 + group.affixes.count), length < word.count || rules.stripsFully && !group.strip.isEmpty else { return false }
            let inner = group.strip.isEmpty ? word.dropFirst(length) : ArraySlice(group.strip + word.dropFirst(length))
            guard !inner.isEmpty else { return false }
            let whole = Array(inner), fitting = group.affixes.filter { rules.prefixes.affixes[$0].condition.holds(atStartOf: whole) }
            guard !fitting.isEmpty else { return false }
            if words.each([], inner, [], { word in
                let set = words.flags(word)
                for prefix in fitting where has(set, rules.prefixes.affixes[prefix].flag) && found(Reading(word: word, prefix: prefix)) { return true }
                return false
            }) { return true }
            return suffixed(inner, by: fitting, found)
        }
    }

    private func suffixed(_ word: ArraySlice<UInt16>, by prefixes: [Int], _ found: (Reading) -> Bool) -> Bool {
        rules.suffixes.each(word) { length, group in
            guard spend(2 + word.count / 8), length < word.count || rules.stripsFully && !group.strip.isEmpty else { return false }
            let rest = word.dropLast(length), tail = group.strip
            guard rest.count + tail.count > 0 else { return false }
            if words.each([], rest, tail, { word in
                guard spend(group.affixes.count * max(1, prefixes.count)) else { return false }
                let set = words.flags(word)
                for suffix in group.affixes {
                    let affix = rules.suffixes.affixes[suffix]
                    let isListed = has(set, affix.flag)
                    guard isListed || !prefixes.isEmpty, affix.condition.holds(atEndOf: rest, tail) else { continue }
                    if prefixes.isEmpty {
                        if found(Reading(word: word, suffix: suffix)) { return true }
                        continue
                    }
                    guard affix.crosses else { continue }
                    for prefix in prefixes {
                        let front = rules.prefixes.affixes[prefix]
                        guard front.crosses, isListed || has(front.next, affix.flag), has(set, front.flag) || has(affix.next, front.flag) else { continue }
                        if found(Reading(word: word, prefix: prefix, suffix: suffix)) { return true }
                    }
                }
                return false
            }) { return true }
            guard !group.following.isEmpty, spend(group.following.count) else { return false }
            let outer = group.following.filter { rules.suffixes.affixes[$0].condition.holds(atEndOf: rest, tail) }
            return !outer.isEmpty && twice(tail.isEmpty ? rest : ArraySlice(rest + tail), by: outer, prefixes, found)
        }
    }

    private func twice(_ word: ArraySlice<UInt16>, by outer: [Int], _ prefixes: [Int], _ found: (Reading) -> Bool) -> Bool {
        rules.suffixes.each(word) { length, group in
            guard !group.leading.isEmpty, spend(1 + group.leading.count * outer.count), length < word.count || rules.stripsFully && !group.strip.isEmpty else { return false }
            let rest = word.dropLast(length), tail = group.strip
            guard rest.count + tail.count > 0 else { return false }
            let pairs = group.leading.flatMap { inner in
                outer.filter { has(rules.suffixes.affixes[inner].next, rules.suffixes.affixes[$0].flag) }.map { (inner, $0) }
            }
            guard !pairs.isEmpty else { return false }
            return words.each([], rest, tail) { word in
                guard spend(pairs.count * max(1, prefixes.count)) else { return false }
                let set = words.flags(word)
                for (inner, suffix) in pairs {
                    let affix = rules.suffixes.affixes[inner], end = rules.suffixes.affixes[suffix]
                    let isListed = has(set, affix.flag)
                    guard isListed || !prefixes.isEmpty, affix.condition.holds(atEndOf: rest, tail) else { continue }
                    if prefixes.isEmpty {
                        if found(Reading(word: word, suffix: suffix, inner: inner)) { return true }
                        continue
                    }
                    guard affix.crosses, end.crosses else { continue }
                    for prefix in prefixes {
                        let front = rules.prefixes.affixes[prefix]
                        guard front.crosses, isListed || has(front.next, affix.flag),
                              has(set, front.flag) || has(affix.next, front.flag) || has(end.next, front.flag) else { continue }
                        if found(Reading(word: word, prefix: prefix, suffix: suffix, inner: inner)) { return true }
                    }
                }
                return false
            }
        }
    }

    func fits(_ reading: Reading, _ place: Place) -> Bool {
        let set = stem(reading)
        let hasPrefix = reading.prefix >= 0, hasSuffix = reading.suffix >= 0
        if hasPrefix || hasSuffix {
            let prefix = hasPrefix ? rules.prefixes.affixes[reading.prefix].next : 0
            let suffix = hasSuffix ? rules.suffixes.affixes[reading.suffix].next : 0
            let inner = reading.inner >= 0 ? rules.suffixes.affixes[reading.inner].next : 0
            if rules.circumfix != 0, has(prefix, rules.circumfix) != (has(suffix, rules.circumfix) || has(inner, rules.circumfix)) { return false }
            if rules.needsAffix != 0, !hasPrefix || has(prefix, rules.needsAffix), !hasSuffix || has(suffix, rules.needsAffix) { return false }
            if place == .alone {
                if marksAffix(reading, rules.onlyInCompound) { return false }
            } else {
                if marksAffix(reading, rules.compoundForbid) { return false }
                if place == .last, hasSuffix, has(suffix, rules.onlyInCompound) { return false }
                if hasSuffix, place != .last, !has(suffix, rules.compoundPermit) { return false }
                if hasPrefix, place != .first, !has(prefix, rules.compoundPermit) { return false }
                if reading.inner >= 0, place != .last, !rules.moreSuffixes { return false }
            }
        } else if has(set, rules.needsAffix) {
            return false
        }
        return place != .alone || !has(set, rules.onlyInCompound)
    }

    func look(_ word: [UInt16], capitals: Bool = false) -> (answer: Answer, reading: Reading?) {
        var result: Reading?, isForbidden = false
        _ = each(word[...]) { reading in
            let set = stem(reading)
            if has(set, rules.forbidden) {
                let isPlain = reading.prefix < 0 && reading.suffix < 0
                if isPlain || fits(reading, .alone) { isForbidden = true }
                return isPlain
            }
            guard capitals || !has(set, SpellingFlagSets.hidden), fits(reading, .alone) else { return false }
            if rules.forbidsWarned, has(set, rules.warned) { return false }
            result = reading
            return true
        }
        if let result { return (.known, result) }
        return (isForbidden ? .forbidden : .unknown, nil)
    }

    func keepsCase(_ reading: Reading?) -> Bool { reading.map { marks($0, rules.keepsCase) } ?? false }
}
