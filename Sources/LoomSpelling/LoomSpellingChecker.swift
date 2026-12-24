public final class LoomSpellingChecker {
    public typealias Load = (LoomSpellingScript, @escaping ([LoomSpellingDictionary]) -> Void) -> Void

    private static let mostKnown = 4_096

    public var onChange: (() -> Void)?

    private let load: Load
    private var dictionaries: [LoomSpellingScript: [LoomSpellingDictionary]] = [:]
    private var known: [String: Bool] = [:]

    public init(load: @escaping Load) { self.load = load }

    public func misspellings(in text: String) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for word in LoomSpellingWord.words(in: text) where !accepts(word.text, word.script) {
            let wrong = word.parts.filter { $0.text.utf16.count > 1 && !accepts($0.text, word.script) }
            result += wrong.isEmpty ? [word.range] : wrong.map(\.range)
        }
        return result
    }

    public func suggestions(for word: String, limit: Int = 8) -> [String] {
        guard limit > 0, let word = LoomSpellingWord.words(in: word).first else { return [] }
        let lists = (dictionaries[word.script] ?? []).map { $0.suggestions(for: word.text, limit: limit) }
        var result: [String] = []
        for place in 0 ..< (lists.map(\.count).max() ?? 0) {
            for list in lists where place < list.count && !result.contains(list[place]) { result.append(list[place]) }
        }
        return Array(result.prefix(limit))
    }

    private func accepts(_ word: String, _ script: LoomSpellingScript) -> Bool {
        if dictionaries[script] == nil {
            dictionaries[script] = []
            load(script) { [weak self] found in
                guard let self, !found.isEmpty else { return }
                self.dictionaries[script] = found
                self.known = [:]
                self.onChange?()
            }
        }
        guard let dictionaries = dictionaries[script], !dictionaries.isEmpty else { return true }
        if let answer = known[word] { return answer }
        let answer = dictionaries.contains { $0.accepts(word) }
        if known.count >= Self.mostKnown { known = [:] }
        known[word] = answer
        return answer
    }
}
