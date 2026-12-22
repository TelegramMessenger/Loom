import XCTest
@testable import LoomCore

final class TextDeletionUnionTests: XCTestCase {
    func testOverlapPreservesSuffixAndUndoDirection() {
        var edit = LoomTextEdit("abcdef")
        edit.select(1..<5, reversed: true)
        edit.delete([3..<5, 1..<4])
        XCTAssertEqual(edit.text, "af")
        XCTAssertEqual(edit.selection, 1..<1)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "abcdef")
        XCTAssertEqual(edit.anchor, 5)
        XCTAssertEqual(edit.caret, 1)
    }

    func testDuplicateAndNestedSpansShiftCompositionOnce() {
        var edit = LoomTextEdit("abcdefghi")
        edit.compose(5..<7)
        edit.delete([1..<4, 2..<3, 1..<4, 8..<9])
        XCTAssertEqual(edit.text, "aefgh")
        XCTAssertEqual(edit.marked, 2..<4)
        XCTAssertEqual(edit.caret, 5)
        edit.unmark()
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "abcdefghi")
    }
}
