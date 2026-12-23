import XCTest
@testable import LoomCore

final class StreamedTextTests: XCTestCase {
    func testSharedPrefixWordBoundariesAndExactMatches() {
        XCTAssertEqual(LoomStreamedText.sharedPrefix("", ""), 0)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("", "abc"), 0)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("abc", ""), 0)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("ab cd", "ab cde"), 5)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("ab cd", "ab cx"), 3)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("ab cd", "ab"), 0)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("ab ", "ab x"), 3)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("ab  x", "ab  y"), 4)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("hello 😀 world", "hello 😀 wide"), "hello 😀 ".utf16.count)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("hello 😀", "hello 😁"), "hello ".utf16.count)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("café latte", "cafè latte"), 0)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("привет мир тест", "привет мир тост"), "привет мир ".utf16.count)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("😀", "😀a"), 2)
        XCTAssertEqual(LoomStreamedText.sharedPrefix("😀a", "😀"), 0)
    }

    func testIsNumericUpdateAcrossDigitsPunctuationAndScripts() {
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("12", "12"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("12", "1,234.56"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("Time 12:34", "Time 9:05"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("Count \u{661}\u{662}", "Count \u{6F3}\u{6F4}\u{66B}\u{665}"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("a...b", "a..b"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("a...b", "a1b"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("a...b", "a...b"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("a:.,1b", "a2b"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("a...b", "a:,:b"))
        XCTAssertFalse(LoomStreamedText.isNumericUpdate("12 items", "12 files"))
        XCTAssertTrue(LoomStreamedText.isNumericUpdate("😀 1", "😀 999"))
    }
}
