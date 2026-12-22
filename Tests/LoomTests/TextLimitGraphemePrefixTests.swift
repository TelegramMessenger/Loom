import XCTest
@testable import LoomCore

final class TextLimitGraphemePrefixTests: XCTestCase {
    func testPasteRetainsOnlyTheFittingAccent() {
        var edit = LoomTextEdit("e", limit: 1)
        edit.replace(with: "\u{301}x")
        XCTAssertEqual(Array(edit.text.utf16), [0x65, 0x301])
        XCTAssertEqual(edit.text.count, 1)
        XCTAssertEqual(edit.selection, 2..<2)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "e")
        XCTAssertEqual(edit.selection, 1..<1)
    }

    func testUnmarkRetainsModifierBeforeSuffix() {
        var edit = LoomTextEdit("👍!", limit: 2)
        edit.place(2)
        edit.mark(with: "🏽x")
        edit.unmark()
        XCTAssertEqual(edit.text, "👍🏽!")
        XCTAssertEqual(edit.selection, 4..<4)
        XCTAssertNil(edit.marked)
        edit.revert()
        XCTAssertEqual(edit.text, "👍!")
    }

    func testOrdinaryPasteAtCapacityStillDoesNothing() {
        var edit = LoomTextEdit("a", limit: 1)
        edit.replace(with: "bc")
        XCTAssertEqual(edit.text, "a")
        XCTAssertEqual(edit.undoDepth, 0)
    }
}
