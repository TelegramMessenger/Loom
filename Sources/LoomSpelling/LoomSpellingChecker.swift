import CLoomBridge
import LoomBridge

public final class LoomSpellingChecker {
    public typealias Load = (LoomSpellingScript, @escaping ([LoomSpellingDictionary]) -> Void) -> Void
    public typealias Work = (_ find: @escaping @Sendable () -> [String], _ done: @escaping ([String]) -> Void) -> Void

    private static let mostKnown = 4_096

    public var onChange: (() -> Void)?
    public private(set) var revision = 0

    private let load: Load
    private let work: Work
    private let keep: (String) -> Void
    private let service: LoomSpellingService?
    private var served: Set<LoomSpellingScript> = []
    private var answers = SpellingAnswers()
    private var dictionaries: [LoomSpellingScript: [LoomSpellingDictionary]] = [:]
    private var learned: Set<String>
    private var ignored: Set<String> = []
    private var known: [String: Bool] = [:]

    public init(learned: some Sequence<String> = [], keep: @escaping (String) -> Void = { _ in }, work: @escaping Work = { find, done in done(find()) }, service: LoomSpellingService? = nil, load: @escaping Load) {
        self.learned = Set(learned)
        self.keep = keep
        self.work = work
        self.load = load
        self.service = service
        service?.onNews = { [weak self] news in
            guard let self, self.answers.take(news) else { return }
            self.announce()
        }
    }

    public func misspellings(in text: String) -> [Range<Int>] {
        guard served.isEmpty, ignored.isEmpty, learned.isEmpty else {
            return misspellings(among: LoomSpellingWord.words(in: text))
        }
        let letters = Array(text.utf16)
        guard !letters.isEmpty else { return [] }
        return checkText(letters)
    }

    public func misspellings(among words: [LoomSpellingWord]) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        if words.count == 1 { return misspellings(of: words[0], [:]) }
        for word in words where dictionaries[word.script] == nil { startLoading(word.script) }
        var batch: [String: Bool] = [:]
        var needed: [LoomSpellingScript: [String]] = [:], seen: [LoomSpellingScript: Set<String>] = [:]
        func gather(_ text: String, _ script: LoomSpellingScript) {
            guard known[text] == nil, !isListed(text), seen[script, default: []].insert(text).inserted else { return }
            needed[script, default: []].append(text)
        }
        for word in words where word.joined.isEmpty && !served.contains(word.script) {
            guard let list = dictionaries[word.script], !list.isEmpty else { continue }
            gather(word.text, word.script)
            for part in word.parts where part.text.utf16.count > 1 { gather(part.text, word.script) }
        }
        for (script, list) in needed {
            guard let dicts = dictionaries[script], !dicts.isEmpty else { continue }
            let answers = list.count == 1
                ? [dicts.contains { $0.accepts(list[0]) }]
                : LoomSpellingDictionary.accepts(dicts, list)
            for (word, ok) in zip(list, answers) {
                batch[word] = ok
                if known.count >= Self.mostKnown { known = [:] }
                known[word] = ok
            }
        }
        return words.flatMap { misspellings(of: $0, batch) }
    }

    public func suggestions(for word: String, limit: Int = 8) -> [String] { finder(word, limit)() }

    public func suggestions(for word: String, limit: Int = 8, isWanted: @escaping @Sendable () -> Bool = { true }, done: @escaping ([String]) -> Void) {
        guard limit > 0, let service, let found = LoomSpellingWord.words(in: word).first, served.contains(found.script) else { return work(finder(word, limit, isWanted), done) }
        service.suggestions(for: found.text, found.script, limit: limit, isWanted: isWanted, done: done)
    }

    public static func merged(_ lists: [[String]], limit: Int) -> [String] {
        var result: [String] = []
        for place in 0 ..< (lists.map(\.count).max() ?? 0) {
            for list in lists where place < list.count && !result.contains(list[place]) { result.append(list[place]) }
        }
        return Array(result.prefix(limit))
    }

    private func finder(_ word: String, _ limit: Int, _ isWanted: @escaping @Sendable () -> Bool = { true }) -> @Sendable () -> [String] {
        guard limit > 0, let word = LoomSpellingWord.words(in: word).first, let dictionaries = dictionaries[word.script] else { return { [] } }
        let text = word.text
        return {
            Self.merged(dictionaries.map { isWanted() ? $0.suggestions(for: text, limit: limit) : [] }, limit: limit)
        }
    }

    public func ignore(_ word: String) {
        guard ignored.insert(plain(word)).inserted else { return }
        changed()
    }

    public func learn(_ word: String) {
        let script = LoomSpellingWord.words(in: word).first?.script, word = plain(word)
        guard learned.insert(word).inserted else { return }
        if let service, let script, served.contains(script) {
            service.learn(word, script) { [keep] in if !$0 { keep(word) } }
        } else {
            keep(word)
        }
        changed()
    }

    private func plain(_ word: String) -> String { LoomSpellingWord.words(in: word).first?.text ?? word }

    private func changed() {
        known = [:]
        announce()
    }

    private func announce() {
        revision += 1
        onChange?()
    }

    private func startLoading(_ script: LoomSpellingScript) {
        dictionaries[script] = []
        load(script) { [weak self] found in
            guard let self, !found.isEmpty || self.service != nil else { return }
            self.dictionaries[script] = found
            if found.isEmpty { self.served.insert(script) }
            self.changed()
        }
    }

    private func checkText(_ letters: [UInt16]) -> [Range<Int>] {
        let kept = dictionaries
        var ids: [UInt64] = [], scripts: [UInt8] = []
        for (script, list) in kept {
            for dictionary in list {
                ids.append(dictionary.id)
                scripts.append(script.code)
            }
        }
        guard let bytes = withExtendedLifetime(kept, {
            LoomSpellingDictionary.read(loom_spelling_misspellings(ids, scripts, ids.count, letters, letters.count))
        }), let count = bytes.first.map(Int.init), bytes.count >= 1 + count else { return [] }
        let seen = bytes[1 ..< 1 + count].compactMap(LoomSpellingScript.init(code:))
        let before = revision
        var needed = false
        for script in seen where dictionaries[script] == nil {
            needed = true
            startLoading(script)
        }
        if needed, revision != before {
            return served.isEmpty && ignored.isEmpty && learned.isEmpty
                ? checkText(letters)
                : misspellings(among: LoomSpellingWord.words(in: letters, 0 ..< letters.count))
        }
        var ranges: [Range<Int>] = [], at = 1 + count
        ranges.reserveCapacity((bytes.count - at) / 8)
        while at + 7 < bytes.count {
            ranges.append(Int(LoomSpellingDictionary.u32(bytes, at)) ..< Int(LoomSpellingDictionary.u32(bytes, at + 4)))
            at += 8
        }
        return ranges
    }

    private func misspellings(of word: LoomSpellingWord, _ batch: [String: Bool]) -> [Range<Int>] {
        guard !word.joined.isEmpty else { return wrong(in: word, batch) }
        var found = word.parts.flatMap { wrong(in: $0, batch) }
        guard !found.isEmpty else { return [] }
        let hasDot = word.text.utf16.contains(0xB7)
        let dotted = hasDot && dictionaries[word.script]?.contains(where: \.usesMiddleDot) == true
        if hasDot, !dotted, !served.contains(word.script) { return found }
        guard !accepts(word, batch) else { return [] }
        for whole in word.joined where found.contains(where: whole.range.overlaps) {
            let right = accepts(whole, batch)
            guard right || dotted else { continue }
            found.removeAll(where: whole.range.overlaps)
            if !right { found.append(whole.range) }
        }
        return found.sorted { $0.lowerBound < $1.lowerBound }
    }

    private func wrong(in word: LoomSpellingWord, _ batch: [String: Bool]) -> [Range<Int>] {
        let parts = word.parts.filter { $0.text.utf16.count > 1 }
        if served.contains(word.script) { parts.forEach { _ = accepts($0, batch) } }
        guard !accepts(word, batch) else { return [] }
        let wrong = parts.filter { !accepts($0, batch) }
        return wrong.isEmpty ? [word.range] : wrong.map(\.range)
    }

    private func accepts(_ word: LoomSpellingWord, _ batch: [String: Bool]) -> Bool {
        let script = word.script, text = word.text
        if dictionaries[script] == nil { startLoading(script) }
        if let service, served.contains(script) {
            if isListed(text) { return true }
            if answers.needs(text) { service.check(text, script) }
            return !answers.wrong.contains(text)
        }
        guard let dictionaries = dictionaries[script], !dictionaries.isEmpty else { return true }
        if isListed(text) { return true }
        if let answer = batch[text] ?? known[text] { return answer }
        let answer = dictionaries.contains { $0.accepts(text) }
        if known.count >= Self.mostKnown { known = [:] }
        known[text] = answer
        return answer
    }

    private static func lower(_ letter: UInt16) -> UInt16 {
        if letter == 0x130 { return 0x69 }
        guard let mapped = Unicode.Scalar(letter)?.properties.lowercaseMapping.utf16, mapped.count == 1 else { return letter }
        return mapped.first ?? letter
    }

    private func isListed(_ word: String) -> Bool {
        if ignored.contains(word) || learned.contains(word) { return true }
        guard !learned.isEmpty else { return false }
        var units = Array(word.utf16)
        guard let first = units.first, case let low = Self.lower(first), low != first, units.dropFirst().allSatisfy({ Self.lower($0) == $0 }) else { return false }
        units[0] = low
        return learned.contains(String(decoding: units, as: UTF16.self))
    }
}
