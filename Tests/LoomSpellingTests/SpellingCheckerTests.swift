@testable import LoomSpelling
import XCTest

final class SpellingCheckerTests: XCTestCase {
    private func texts(_ text: String) -> [String] { LoomSpellingWord.words(in: text).map(\.text) }

    private func checker() throws -> LoomSpellingChecker {
        let english = try SpellingSamples.english(), russian = try SpellingSamples.russian()
        return LoomSpellingChecker { script, done in
            switch script {
            case .latin: done([english])
            case .cyrillic: done([russian])
            default: break
            }
        }
    }

    private func marked(_ checker: LoomSpellingChecker, _ text: String) -> [String] {
        let units = Array(text.utf16)
        return checker.misspellings(in: text).map { String(decoding: units[$0], as: UTF16.self) }
    }

    func testWordsOfAText() {
        XCTAssertEqual(texts("Hello, world! It's 5pm (well-known) x"), ["Hello", "world", "It's", "well-known"])
        XCTAssertEqual(texts("слово.Другое и т.д. «кавычки»"), ["слово", "Другое", "кавычки"])
        XCTAssertEqual(LoomSpellingWord.words(in: "👍🏽 привет").map(\.range), [5..<11])
    }

    func testAddressesNamesAndCodeAreNoWords() {
        XCTAssertEqual(texts("see https://telegrm.org/blgo www.exmaple.com me@exmaple.com @durvo #hashtga /strat a\\b file_nmae sha256 v2ray USB"), ["see"])
        XCTAssertEqual(texts("and/or iPhoneом"), ["and", "or"])
    }

    func testMarksCoverOnlyTheWrongPart() throws {
        let checker = try checker()
        XCTAssertEqual(marked(checker, "hello wrold, привет мошина"), ["wrold", "мошина"])
        XCTAssertEqual(marked(checker, "машина-лапма"), ["лапма"])
        XCTAssertEqual(marked(checker, "hello world"), [])
    }

    func testInvisibleAndUnbreakableHyphensAndLooseMarksAreNoMistakes() throws {
        let checker = try checker()
        XCTAssertEqual(marked(checker, "hel\u{AD}lo кто\u{2011}то по\u{2011}русски"), [])
        XCTAssertEqual(marked(checker, "hello caf\u{65}\u{301}"), [])
        XCTAssertEqual(LoomSpellingWord.words(in: "мо\u{438}\u{306} дом").map(\.text), ["мой", "дом"])
        XCTAssertEqual(LoomSpellingWord.words(in: "мо\u{438}\u{306} дом").map(\.range), [0..<4, 5..<8])
        XCTAssertEqual(marked(checker, "машина\u{2011}лап\u{AD}ма"), ["лап\u{AD}ма"])
        XCTAssertEqual(checker.suggestions(for: "лап\u{AD}ма").first, "лампа")
    }

    func testScriptsWithoutSpacesAreLeftOut() {
        XCTAssertEqual(LoomSpellingWord.words(in: "สวัสดีครับ 你好 こんにちは"), [])
        XCTAssertNil(LoomSpellingScript(language: "th"))
    }

    func testAScriptWithoutADictionaryIsNotChecked() throws {
        XCTAssertEqual(marked(try checker(), "γεια σου hello"), [])
    }

    func testNothingIsMarkedUntilTheDictionaryIsThere() throws {
        var finish: (([LoomSpellingDictionary]) -> Void)?, asked = 0
        let checker = LoomSpellingChecker { _, done in (finish, asked) = (done, asked + 1) }
        var changes = 0
        checker.onChange = { changes += 1 }
        XCTAssertEqual(checker.misspellings(in: "wrold and wrold"), [])
        XCTAssertEqual(checker.misspellings(in: "wrold"), [])
        XCTAssertEqual(asked, 1)
        finish?([try SpellingSamples.english()])
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(checker.misspellings(in: "wrold"), [0..<5])
        XCTAssertEqual(checker.suggestions(for: "wrold").first, "world")
    }

    func testSuggestionsOfSeveralDictionariesTakeTurns() throws {
        let first = try SpellingSamples.dictionary("SET UTF-8\nTRY abcdt\n", "2\ncat\nbat\n"), second = try SpellingSamples.dictionary("SET UTF-8\nTRY rh\n", "2\nrat\nhat\n")
        let checker = LoomSpellingChecker { _, done in done([first, second]) }
        XCTAssertEqual(checker.misspellings(in: "cat rat zat"), [8..<11])
        XCTAssertEqual(checker.suggestions(for: "zat"), ["bat", "rat", "cat", "hat"])
        XCTAssertEqual(checker.suggestions(for: "zat", limit: 1), ["bat"])
    }
}
