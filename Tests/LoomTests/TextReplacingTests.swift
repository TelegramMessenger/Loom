import Foundation
import XCTest
@testable import LoomCore

final class TextReplacingTests: XCTestCase {
    private let libs = LoomLibraries.standard

    private static let corpus: [(String, String, String)] = [
        ("a\n\n\n\nb", "\n\n\n", "\n\n"),
        ("\r\n\n\n\n", "\n\n\n", "\n\n"),
        ("\n\r\n\n\n", "\n\n\n", "\n\n"),
        ("cafe\u{301} café", "é", "e"),
        ("cafe\u{301}", "e", "E"),
        ("e\u{301}\u{302}", "e\u{301}", "x"),
        ("👨‍👩‍👧 👨", "👨", "M"),
        ("🇺🇸🇺🇸", "🇸🇺", "X"),
        ("Ǆ", "D", "d"),
        ("ﬁ", "fi", "F"),
        ("abc", "", "x"),
        ("", "a", "b"),
        ("aaaa", "aa", "a"),
        ("x\u{2028}y", "\u{2028}", "\n"),
        ("ÅÅ", "A\u{30A}", "a"),
        ("한글", "ㅎ", "h"),
        ("a\r\n\n\n\nb", "\n\n\n", "\n\n"),
        ("a\r\n\n\nb", "\n\n\n", "\n\n"),
    ]

    func testReplacingMatchesFoundationWithoutOptions() {
        for (text, target, replacement) in Self.corpus {
            let expected = target.isEmpty ? text : text.replacingOccurrences(of: target, with: replacement)
            XCTAssertEqual(libs.callPure("text.replacing", [.string(text), .string(target), .string(replacement)]), .string(expected), "\(text.debugDescription) \(target.debugDescription)")
        }
    }

    func testFindMatchesFoundationRangeOf() {
        for (text, target, _) in Self.corpus {
            let expected: Value = target.isEmpty ? .null : text.range(of: target).map { .int(text.utf16.distance(from: text.utf16.startIndex, to: $0.lowerBound)) } ?? .null
            XCTAssertEqual(libs.callPure("text.find", [.string(text), .string(target)]), expected, "\(text.debugDescription) \(target.debugDescription)")
        }
        XCTAssertEqual(libs.callPure("text.find", [.string("a\r\n\n\nb"), .string("\n\n\n")]), .null)
        XCTAssertEqual(libs.callPure("text.find", [.string("a\r\n\n\n\nb"), .string("\n\n\n")]), .int(3))
    }

    func testReplacingRejectsOversizedInput() {
        let big = String(repeating: "a", count: 65_537)
        XCTAssertEqual(libs.callPure("text.replacing", [.string(big), .string("a"), .string("b")]), .null)
        XCTAssertEqual(libs.callPure("text.replacing", [.string(String(repeating: "a", count: 40_000)), .string("a"), .string("bb")]), .null)
        XCTAssertEqual(libs.callPure("text.replacing", [.int(1), .string("a"), .string("b")]), .null)
        XCTAssertEqual(libs.callPure("text.replacing", [.string(String(repeating: "a", count: 65_536)), .string("a"), .string(String(repeating: "b", count: 65_536))]), .null)
        XCTAssertEqual(libs.callPure("text.replacing", [.string("a" + String(repeating: "x", count: 65_535)), .string("a"), .string(String(repeating: "b", count: 65_536))]), .null)
        XCTAssertEqual(libs.callPure("text.replacing", [.string(String(repeating: "a", count: 32_768)), .string("a"), .string("bb")]), .string(String(repeating: "b", count: 65_536)))
        XCTAssertEqual(libs.callPure("text.replacing", [.string(String(repeating: "a", count: 32_769)), .string("a"), .string("bb")]), .null)
    }

    func testReplacingMatchesFoundationAcrossRandomizedUnicodeInputs() {
        let pieces = ["", "a", "b", " ", "\n", "\r", "\r\n", "e", "\u{301}", "\u{302}", "é", "ﬁ", "fi", "👨", "👨‍👩‍👧", "🇺🇸", "\u{2028}"]
        var state: UInt64 = 0x5EED_9876_5432_0002
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        for _ in 0..<1_000 {
            var text = ""
            for _ in 0..<next(12) { text += pieces[next(pieces.count)] }
            var target = ""
            for _ in 0..<next(3) { target += pieces[next(pieces.count)] }
            var replacement = ""
            for _ in 0..<next(3) { replacement += pieces[next(pieces.count)] }
            let expected = target.isEmpty ? text : text.replacingOccurrences(of: target, with: replacement)
            XCTAssertEqual(libs.callPure("text.replacing", [.string(text), .string(target), .string(replacement)]), .string(expected), "\(text.debugDescription) / \(target.debugDescription)")
        }
    }
}
