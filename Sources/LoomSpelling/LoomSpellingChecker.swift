import CLoomBridge
import LoomBridge

public struct LoomSpellingCheck: Equatable, Sendable {
    public let checked: Range<Int>
    public let misspellings: [Range<Int>]
    public let typed: Range<Int>?
}

private final class SpellingMade {
    var guesses = SpellingGuesses()
}

public final class LoomSpellingChecker {
    public typealias Work = (_ find: @escaping @Sendable () -> [UInt32], _ done: @escaping ([UInt32]) -> Void) -> Void

    public var onChange: (() -> Void)?
    public private(set) var revision = 0
    private let speller: LoomBridgeObject
    private let work: Work?

    private init(_ speller: LoomBridgeObject, _ work: Work?) { (self.speller, self.work) = (speller, work) }

    public convenience init?(_ id: UInt64, work: Work? = nil) {
        guard let speller = try? LoomBridgeObject(LoomBridgeAnswer(id: id, length: 0, state: LOOM_BRIDGE_DONE)) else { return nil }
        self.init(speller, work)
    }

    public convenience init?(affixes: String, words: String, work: Work? = nil) {
        let (affixes, words) = (Array(affixes.utf8), Array(words.utf8))
        guard let speller = try? LoomBridgeObject(loom_spelling_open(affixes, affixes.count, words, words.count)) else { return nil }
        self.init(speller, work)
    }

    public func misspellings(in text: String) -> [Range<Int>] {
        let letters = Array(text.utf16)
        return check(letters, in: letters.indices).misspellings
    }

    public func check(_ letters: [UInt16], in range: Range<Int>, typingAt caret: Int? = nil, mostLetters: Int = .max, longestTurn: UInt64 = .max) -> LoomSpellingCheck {
        let reading = SpellingReading(letters, in: range, dictionaries: dictionaries, served: served, lists: lists(), mostLetters: mostLetters, caret: caret ?? .max, longestTurn: longestTurn)
        let before = revision
        for (code, script) in LoomSpellingScript.allCases.enumerated() where reading.present & 1 << code != 0 && dictionaries[script] == nil {
            startLoading(script)
        }
        if revision == before {
            let unknown = reading.asked.filter { answers.needs($0.word) }
            unknown.forEach { service?.check($0.word, $0.script) }
            if !unknown.contains(where: { answers.wrong.contains($0.word) }) {
                return LoomSpellingCheck(checked: reading.checked, misspellings: reading.misspellings, typed: reading.typed)
            }
        }
        return check(letters, in: range, typingAt: caret, mostLetters: mostLetters, longestTurn: longestTurn)
    }

    public func suggestions(for word: String, limit: Int = 8) -> [String] { finder(word, limit)().words }

    public func suggestions(for word: String, limit: Int = 8, isWanted: @escaping @Sendable () -> Bool = { true }, done: @escaping ([String]) -> Void) {
        guesses(for: word, limit: limit, isWanted: isWanted) { done($0.words) }
    }

    func guesses(for word: String, limit: Int, isWanted: @escaping @Sendable () -> Bool, done: @escaping (SpellingGuesses) -> Void) {
        guard limit > 0, let service, let found = LoomSpellingWord.words(in: word).first, served.contains(found.script) else {
            let find = finder(word, limit, isWanted), made = SpellingMade()
            return work({ made.guesses = find(); return made.guesses.words }) { done(SpellingGuesses(words: $0, correction: made.guesses.correction)) }
        }
        service.suggestions(for: found.text, found.script, limit: limit, isWanted: isWanted) { done(.offered(found.text, written: word, found: $0, limit: limit)) }
    }

    private func finder(_ word: String, _ limit: Int, _ isWanted: @escaping @Sendable () -> Bool = { true }) -> @Sendable () -> SpellingGuesses {
        guard limit > 0, let found = LoomSpellingWord.words(in: word).first, let dictionaries = dictionaries[found.script], let last = dictionaries.last else { return { SpellingGuesses() } }
        let text = found.text
        return {
            let earlier = dictionaries.dropLast().map { isWanted() ? SpellingGuesses.offered(text, written: "", asking: [$0], limit: limit).words : [] }
            return .offered(text, written: word, found: earlier, asking: isWanted() ? [last] : [], limit: limit)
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

    private func lists() -> SpellingLists {
        if let packed { return packed }
        let made = SpellingLists(ignored: stamped(ignored), learned: stamped(learned), refused: stamped(answers.wrong))
        packed = made
        return made
    }

    private func stamped(_ words: Set<String>) -> [UInt16] {
        guard !words.isEmpty else { return [] }
        let stamp = UInt64.random(in: .min ... .max)
        return (0 ..< 4).map { UInt16(truncatingIfNeeded: stamp >> ($0 * 16)) } + LoomSpellingDictionary.pack(words)
    }

    private func changed() {
        packed = nil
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
}
