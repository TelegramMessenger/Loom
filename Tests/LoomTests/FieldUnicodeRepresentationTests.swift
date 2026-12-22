import XCTest
@testable import LoomCore

final class FieldUnicodeRepresentationTests: XCTestCase {
    func testEquivalentReplacementChangesUnitsAndCanBeUndone() {
        var editor = LoomFieldEditor(text: "\u{E9}")
        let result = editor.replaceText(utf16Start: 0, utf16End: 1, text: "e\u{301}", newCursorPosition: 1)
        XCTAssertTrue(result.textChanged)
        XCTAssertEqual(Array(editor.text.utf16), [0x65, 0x301])
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))
        XCTAssertEqual(editor.edit.undoDepth, 1)
        XCTAssertTrue(editor.revert().textChanged)
        XCTAssertEqual(Array(editor.text.utf16), [0xE9])
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 1, end: 1))
    }

    func testResetDistinguishesIdenticalAndEquivalentText() {
        var editor = LoomFieldEditor()
        editor.commitText("e\u{301}", newCursorPosition: 1)
        XCTAssertFalse(editor.reset(text: "e\u{301}").anyChange)
        XCTAssertEqual(editor.edit.undoDepth, 1)
        let reset = editor.reset(text: "\u{E9}")
        XCTAssertTrue(reset.textChanged)
        XCTAssertTrue(reset.selectionChanged)
        XCTAssertEqual(editor.utf16Count, 1)
        XCTAssertEqual(editor.edit.undoDepth, 0)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 1, end: 1))
    }
}
