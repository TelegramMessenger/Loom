import Foundation
import XCTest
@testable import LoomCore

final class RegexBoundaryTests: XCTestCase {
    func testUnanchoredSearchRestartsAfterFailedAssertion() {
        let input = "...cat_1 cat bobcat cat2 CAT cat"
        XCTAssertEqual(LoomRegex.findAll(input, pattern: #"\bcat\b"#), ["cat", "cat"])
        XCTAssertEqual(LoomRegex.extract(input, pattern: #"\Bcat\b"#), "cat")
        XCTAssertEqual(LoomRegex.matches("...cat", pattern: #"\bcat$"#), true)
        XCTAssertEqual(LoomRegex.matches("cat_2", pattern: #"^cat\b"#), false)
        XCTAssertEqual(LoomRegex.extract("  aa!", pattern: #"^z|\b(a{2})\b"#, group: 1), "aa")
    }

    func testEmptyMatchesAndLimits() {
        XCTAssertEqual(LoomRegex.findAll("", pattern: #"\b"#), [])
        XCTAssertEqual(LoomRegex.findAll("", pattern: #"\B"#), [""])
        XCTAssertEqual(LoomRegex.findAll("ab cd", pattern: #"(\b)"#, group: 1), ["", "", "", ""])
        XCTAssertEqual(LoomRegex.findAll("ab cd", pattern: #"\B"#), ["", ""])
        XCTAssertEqual(LoomRegex.findAll("!", pattern: #"\B"#), ["", ""])
        XCTAssertEqual(LoomRegex.findAll(String(repeating: "a ", count: 100), pattern: #"\b"#, limit: 80)?.count, 64)
        XCTAssertEqual(LoomRegex.extract(String(repeating: "!", count: 4095) + "a", pattern: #"\ba"#), "a")
    }

    func testSearchUsesAbsoluteNeighborsAndCapturePriority() {
        let cache = LoomRegex.ProgramCache()
        for _ in 0..<2 {
            XCTAssertEqual(LoomRegex.findAll("abcd", pattern: #"\b\w"#, cache: cache), ["a"])
            XCTAssertEqual(LoomRegex.findAll("abcd", pattern: #"\B\w"#, cache: cache), ["b", "c", "d"])
            XCTAssertEqual(LoomRegex.findAll("xy a", pattern: #"(\b\w)|(\B\w)"#, group: 2, cache: cache), ["y"])
            XCTAssertEqual(LoomRegex.matches("!a", pattern: #"\b\w"#, cache: cache), true)
            XCTAssertEqual(LoomRegex.extract("foo", pattern: #"(\b)*foo\b"#), "foo")
        }
    }

    func testScalarNeighborsMatchASCIIWordClass() {
        let input = "🧾idЖ_2éa\u{301}3\u{0}X"
        XCTAssertEqual(LoomRegex.findAll(input, pattern: #"\b\w+\b"#), ["id", "_2", "a", "3", "X"])
        XCTAssertEqual(LoomRegex.matches("é🧾", pattern: #"\b"#), false)
        XCTAssertEqual(LoomRegex.matches("🧾a", pattern: #"🧾\ba"#), true)
        XCTAssertEqual(LoomRegex.matches("x\u{0}", pattern: #"x$"#), false)
        XCTAssertEqual(LoomRegex.matches("a\\b", pattern: #"\\b"#), true)
    }

    func testFiltersAndUnsupportedForms() {
        XCTAssertTrue(LoomTextFilter.allows(#"\b[a-z]+\b"#, "cat"))
        XCTAssertFalse(LoomTextFilter.allows(#"\b[a-z]+\b"#, "cat2"))
        XCTAssertFalse(LoomTextFilter.allows(#"\b[a-z]\b"#, "ab"))
        for pattern in [#"[\b]"#, #"[\B]"#, #"\b+"#, #"\B{2}"#, #"\b?"#] {
            XCTAssertNil(LoomRegex.matches("a", pattern: pattern))
            XCTAssertNil(LoomRegex.findAll("a", pattern: pattern))
            XCTAssertNil(LoomRegex.filter(pattern))
        }
    }

    func testASCIIAgainstFoundation() throws {
        let patterns = [#"\b\w+\b"#, #"\B\w"#, #"\b[a_]{1,3}\B"#, #"\B!\B"#, #"a\b|\B_"#, #"^\b.*\b$"#]
        let alphabet = ["a", "_", "!", "2"]
        for pattern in patterns {
            let reference = try NSRegularExpression(pattern: pattern)
            for code in 1...1365 {
                var value = code
                var input = ""
                while value > 1 {
                    input += alphabet[(value - 2) % 4]
                    value = (value - 2) / 4 + 1
                }
                let expected = reference.matches(in: input, range: NSRange(input.startIndex..., in: input)).map {
                    (input as NSString).substring(with: $0.range)
                }
                let actual = try XCTUnwrap(LoomRegex.findAll(input, pattern: pattern))
                XCTAssertEqual(actual, expected, "\(pattern) on \(input)")
                XCTAssertEqual(LoomRegex.matches(input, pattern: pattern), !expected.isEmpty)
            }
        }
    }
}
