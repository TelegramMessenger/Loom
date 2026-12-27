import LoomSpelling
import XCTest

final class SpellingSimilarityTests: XCTestCase {
    func testAWordWithThreeOtherLettersIsNotOffered() throws {
        let dictionary = try SpellingSamples.dictionary("SET UTF-8\n", "1\nabcdefghijklm\n")
        XCTAssertEqual(dictionary.suggestions(for: "xbcdefyhijklm", limit: 1), ["abcdefghijklm"])
        XCTAssertEqual(dictionary.suggestions(for: "xbcdefyhijkzm", limit: 1), [])
    }
}
