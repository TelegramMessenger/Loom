import Foundation
import XCTest
@testable import LoomCore

final class TrimCharactersTests: XCTestCase {
    private let libs = LoomLibraries.standard

    private static func legacyTrimmed(_ text: String) -> String {
        var string: String = text
        string = string.replacingOccurrences(of: "\u{2028}", with: "\n")
        while !string.isEmpty, let index = string.rangeOfCharacter(from: NSCharacterSet.whitespacesAndNewlines), index.lowerBound == string.startIndex {
            string = String(string[index.upperBound..<string.endIndex])
        }
        while !string.isEmpty, let index = string.rangeOfCharacter(from: NSCharacterSet.whitespacesAndNewlines, options: .literal, range: string.index(string.endIndex, offsetBy: -1) ..< string.endIndex) {
            string = String(string[..<index.lowerBound])
        }
        return string
    }

    private static let corpus = [
        "", " ", "\n", "x", "  +15550100  ", "\n\nline\n", "x \u{301}", " \u{301}x", "x\u{301} ", "\r\nx\r\n", "\u{2028}a\u{2028}",
        "\t x \t", "\u{00A0}x\u{00A0}", "x\u{2029}", "\u{3000}日本\u{3000}", "👍🏽 ", " 👨‍👩‍👧 ", "e\u{301} ", "a\u{200B}", "\u{FEFF}a",
        "x \u{301}\u{302}", "x\n\u{301}", "  \u{301}  ", "\u{301}", "ab c", "x \u{20E3}", "🇺🇸 \u{301}",
        " \u{301}\n", " \u{301} ", "a\u{301} \u{302}", "a \u{301} \u{301} \u{301}", "\r\n\r\n", " \r\n x \n\r ",
        String(repeating: " ", count: 65_536),
        "x" + String(repeating: " ", count: 65_535),
        String(repeating: " ", count: 65_535) + "x",
        " \u{301}" + String(repeating: "\u{302}", count: 4_096),
        "a" + String(repeating: " \u{301}", count: 4_096),
    ]

    func testTrimCharactersMatchesTheLegacyTrimmedString() {
        for text in Self.corpus {
            XCTAssertEqual(libs.callPure("text.trimCharacters", [.string(text)]), .string(Self.legacyTrimmed(text)), text.debugDescription)
        }
        XCTAssertEqual(libs.callPure("text.trimCharacters", [.string("x \u{301}")]), .string("x"))
        XCTAssertNotEqual("x \u{301}".trimmingCharacters(in: .whitespacesAndNewlines), "x")
    }

    func testTrimCharactersMatchesLegacyAcrossRandomizedUnicodeInputs() {
        let pieces = ["", " ", "\t", "\n", "\r", "\r\n", "\u{00A0}", "\u{2028}", "\u{2029}", "\u{3000}", "\u{FEFF}", "\u{200B}", "\u{301}", "\u{302}", "\u{20E3}", "a", "é", "日", "🇺🇸", "👨‍👩‍👧"]
        var state: UInt64 = 0x5EED_1234_ABCD_0001
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        for _ in 0..<2_000 {
            let count = next(10)
            var input = ""
            for _ in 0..<count { input += pieces[next(pieces.count)] }
            XCTAssertEqual(libs.callPure("text.trimCharacters", [.string(input)]), .string(Self.legacyTrimmed(input)), input.debugDescription)
        }
    }

    func testTrimCharactersRejectsOversizedAndNonStringInput() {
        XCTAssertEqual(libs.callPure("text.trimCharacters", [.string(String(repeating: " ", count: 65_537))]), .null)
        XCTAssertEqual(libs.callPure("text.trimCharacters", [.int(1)]), .null)
    }
}
