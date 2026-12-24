#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomSpelling
import XCTest

final class SpellerTests: XCTestCase {
    private func write(_ files: [String: String], _ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speller-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        try body(folder)
    }

    private func environment(_ folder: URL, _ language: String) -> [String: String] {
        ["DICPATH": folder.path, "LANG": language, "XDG_DATA_HOME": folder.path, "XDG_DATA_DIRS": folder.path]
    }

    func testDictionariesFollowTheLanguagesOfTheUser() {
        let files = Dictionary(uniqueKeysWithValues: ["de_AT", "de_DE", "en_GB", "en_US", "ru_RU", "uk_UA", "fr"].map { ($0, URL(fileURLWithPath: "/d/" + $0)) })
        func chosen(_ script: LoomSpellingScript, _ environment: [String: String]) -> [String] {
            Speller.choose(from: files, for: script, languages: Speller.languages(environment)).map(\.lastPathComponent)
        }
        XCTAssertEqual(chosen(.cyrillic, ["LANG": "ru_RU.UTF-8"]), ["ru_RU"])
        XCTAssertEqual(chosen(.greek, ["LANG": "en_US.UTF-8"]), [])
        #if os(Linux)
        XCTAssertEqual(chosen(.latin, ["LANG": "de_AT.UTF-8"]), ["de_AT"])
        XCTAssertEqual(chosen(.latin, ["LANGUAGE": "de:fr_CA:en", "LANG": "de_DE.UTF-8"]), ["de_DE", "fr", "en_GB"])
        XCTAssertEqual(chosen(.latin, ["LANG": "ru_RU.UTF-8"]), ["en_US"])
        XCTAssertEqual(chosen(.latin, ["LANG": "C.UTF-8"]), ["en_US"])
        XCTAssertEqual(chosen(.cyrillic, ["LANG": "en_US.UTF-8"]), ["ru_RU", "uk_UA"])
        #endif
    }

    func testOnlyPairsOfFilesAreDictionariesAndTheFirstFolderWins() throws {
        try write(["en_US.aff": "", "en_US.dic": "", "fr.dic": "", "hyph_de.dic": "", "hyph_de.aff": ""]) { first in
            try write(["en_US.aff": "", "en_US.dic": "", "ru_RU.aff": "", "ru_RU.dic": ""]) { second in
                let found = Speller.dictionaries(in: [first, second, first.appendingPathComponent("missing")])
                XCTAssertEqual(found.keys.sorted(), ["en_US", "ru_RU"])
                XCTAssertEqual(found["en_US"]?.path, first.appendingPathComponent("en_US").path)
            }
        }
    }

    func testCheckingATextListsItsMistakes() throws {
        try write(["en_US.aff": "SET UTF-8\nTRY aehlorstw\nSFX S Y 1\nSFX S 0 s .\n", "en_US.dic": "2\nhello\nworld/S\n", "ru_RU.aff": "SET UTF-8\nTRY аеи\n", "ru_RU.dic": "1\nпривет\n"]) { folder in
            let environment = environment(folder, "en_US.UTF-8")
            XCTAssertEqual(try Speller.check("Hello wrolds, првиет qqqqqq", environment: environment, home: folder), ["wrolds: worlds, world", "првиет: привет", "qqqqqq"])
            XCTAssertEqual(try Speller.check("Hello worlds, привет", environment: environment, home: folder), [])
            XCTAssertEqual(try Speller.check("12:30 👍", environment: environment, home: folder), [])
            XCTAssertThrowsError(try Speller.check("γεια σου", environment: environment, home: folder))
        }
    }

    func testABrokenDictionaryIsAnError() throws {
        try write(["en_US.aff": "SET KLINGON\n", "en_US.dic": "1\nhello\n"]) { folder in
            XCTAssertThrowsError(try Speller.check("hello", environment: environment(folder, "en_US.UTF-8"), home: folder))
        }
    }

    func testTheOptionTakesOneTextAlone() throws {
        XCTAssertEqual(try Options(["--spell", "a text"]).spell, "a text")
        XCTAssertThrowsError(try Options(["--spell"]))
        XCTAssertThrowsError(try Options(["screen.loom", "--spell", "a"]))
        XCTAssertThrowsError(try Options(["--spell", "a", "--size", "10x10"]))
    }
}
#endif
