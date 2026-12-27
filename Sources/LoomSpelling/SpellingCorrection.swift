import CLoomBridge
import LoomBridge

extension LoomSpellingWord {
    public static func finished(in letters: [UInt16]) -> (word: LoomSpellingWord, startsSentence: Bool)? {
        guard !letters.isEmpty, let bytes = LoomSpellingDictionary.read(loom_spelling_finished(letters, letters.count)), !bytes.isEmpty else { return nil }
        var at = 1
        guard let word = decode(bytes, &at) else { return nil }
        return (word, bytes[0] != 0)
    }
}

extension LoomSpellingChecker {
    public func correction(for word: LoomSpellingWord, startsSentence: Bool, isWanted: @escaping @Sendable () -> Bool = { true }, done: @escaping (String?) -> Void) {
        guard SpellingCorrection.mayChange(word.text, startsSentence: startsSentence) else { return done(nil) }
        suggestions(for: word.text, isWanted: isWanted) { done(SpellingCorrection.choice(for: word.text, among: $0)) }
    }
}

enum SpellingCorrection {
    static func mayChange(_ word: String, startsSentence: Bool) -> Bool {
        let units = Array(word.utf16)
        return loom_spelling_may_change(units, units.count, startsSentence)
    }

    static func choice(for word: String, among found: [String]) -> String? {
        let units = Array(word.utf16), candidates = LoomSpellingDictionary.pack(found)
        guard let bytes = LoomSpellingDictionary.read(loom_spelling_choice(units, units.count, candidates, candidates.count)), !bytes.isEmpty else { return nil }
        return LoomSpellingDictionary.decodeUTF8(bytes, 0, bytes.count)
    }
}
