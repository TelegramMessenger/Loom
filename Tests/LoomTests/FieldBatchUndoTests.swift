import LoomCore
import XCTest

final class FieldBatchUndoTests: XCTestCase {
    func testAutocorrectionAndSpaceRestorePrecompositionSelection() {
        var field = LoomFieldEditor(text: "😀teh!", sessionID: 1)
        field.setSelection(utf16Start: 5, utf16End: 2)
        field.setComposingText("th", newCursorPosition: 1)
        field.beginBatchEdit(session: 1)
        field.commitText("the", newCursorPosition: 1)
        field.beginBatchEdit(session: 1)
        field.commitText(" ", newCursorPosition: 1)
        XCTAssertTrue(field.endBatchEdit(session: 2).rejected)
        XCTAssertFalse(field.endBatchEdit(session: 1).committed)
        XCTAssertTrue(field.endBatchEdit(session: 1).committed)
        XCTAssertEqual(field.text, "😀the !")
        XCTAssertEqual(field.commitCount, 1)
        XCTAssertEqual(field.edit.undoDepth, 1)
        field.edit.revert()
        XCTAssertEqual(field.text, "😀teh!")
        XCTAssertEqual(field.edit.anchor, 5)
        XCTAssertEqual(field.edit.caret, 2)
        XCTAssertFalse(field.edit.revertible)
    }

    func testBatchEndingInPreeditKeepsDraftSeparate() {
        var field = LoomFieldEditor(text: "x👍🏽")
        field.beginBatchEdit()
        field.deleteSurroundingTextInCodePoints(beforeCodePoints: 1, afterCodePoints: 0)
        field.commitText(" ", newCursorPosition: 1)
        field.setComposingText("ni", newCursorPosition: 1)
        field.endBatchEdit()
        XCTAssertEqual(field.markedText, "ni")
        XCTAssertEqual(field.edit.undoDepth, 1)
        field.beginBatchEdit()
        field.setComposingText("nih", newCursorPosition: 1)
        XCTAssertFalse(field.endBatchEdit().committed)
        field.finishComposingText()
        field.revert()
        XCTAssertEqual(field.text, "x ")
        field.revert()
        XCTAssertEqual(field.text, "x👍🏽")
        XCTAssertFalse(field.edit.revertible)
    }

    func testNoNetChangePreservesFullHistory() {
        var field = LoomFieldEditor()
        for _ in 0..<LoomTextEdit.undoLimit { field.commitText("a", newCursorPosition: 1) }
        field.beginBatchEdit()
        for _ in 0...LoomTextEdit.undoLimit { field.commitText("b", newCursorPosition: 1) }
        field.deleteSurroundingText(beforeUTF16: LoomTextEdit.undoLimit + 1, afterUTF16: 0)
        field.endBatchEdit()
        for _ in 0..<LoomTextEdit.undoLimit { field.revert() }
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.edit.revertible)
    }

    func testSessionEndFinalizesBatchAndCompositionTogether() {
        var field = LoomFieldEditor(text: "a", sessionID: 1)
        field.beginBatchEdit(session: 1)
        field.beginBatchEdit(session: 1)
        field.commitText("b", newCursorPosition: 1)
        field.setComposingText("日", newCursorPosition: 1)
        XCTAssertTrue(field.endSession().committed)
        XCTAssertEqual(field.text, "ab日")
        XCTAssertEqual(field.batchDepth, 0)
        field.beginSession(2)
        field.commitText("!", newCursorPosition: 1, session: 2)
        field.revert()
        XCTAssertEqual(field.text, "ab日")
        field.revert()
        XCTAssertEqual(field.text, "a")
    }

    func testResetAndUndoRebaseAnOpenBatch() {
        var field = LoomFieldEditor()
        field.beginBatchEdit()
        field.commitText("old", newCursorPosition: 1)
        field.reset(text: "new")
        XCTAssertFalse(field.edit.revertible)
        field.commitText("1", newCursorPosition: 1)
        field.commitText("2", newCursorPosition: 1)
        XCTAssertTrue(field.edit.revertible)
        XCTAssertFalse(field.revert().committed)
        XCTAssertEqual(field.text, "new")
        field.commitText("3", newCursorPosition: 1)
        field.endBatchEdit()
        field.revert()
        XCTAssertEqual(field.text, "new")
        XCTAssertFalse(field.edit.revertible)
    }

    func testReplacementRestoresBatchEntryRatherThanTemporarySelection() {
        var field = LoomFieldEditor(text: "é!")
        field.beginBatchEdit()
        field.setSelection(utf16Start: 0, utf16End: 1)
        field.replaceText(utf16Start: 0, utf16End: 1, text: "e\u{301}", newCursorPosition: 1)
        field.endBatchEdit()
        XCTAssertEqual(Array(field.text.utf16), [101, 769, 33])
        field.revert()
        XCTAssertEqual(Array(field.text.utf16), [233, 33])
        XCTAssertEqual(field.edit.selection, 2..<2)
    }

    func testRedoRestoresTheEntireBatchAndDirectionalSelection() {
        var field = LoomFieldEditor(text: "α")
        field.beginBatchEdit()
        field.commitText("😀", newCursorPosition: 1)
        field.commitText("β", newCursorPosition: 1)
        field.setSelection(utf16Start: 4, utf16End: 1)
        field.endBatchEdit()
        field.revert()
        XCTAssertEqual(field.text, "α")
        XCTAssertTrue(field.redo().committed)
        XCTAssertEqual(field.text, "α😀β")
        XCTAssertEqual(field.edit.anchor, 4)
        XCTAssertEqual(field.edit.caret, 1)
        XCTAssertFalse(field.redo().committed)
        field.revert()
        XCTAssertEqual(field.text, "α")
    }

    func testDraftCancellationAndNetZeroBatchPreserveRedo() {
        var field = LoomFieldEditor(text: "a")
        field.commitText("b", newCursorPosition: 1)
        field.revert()
        field.setComposingText("仮", newCursorPosition: 1)
        XCTAssertFalse(field.redo().committed)
        field.revert()
        field.beginBatchEdit()
        field.commitText("c", newCursorPosition: 1)
        XCTAssertFalse(field.edit.canRedo)
        field.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0)
        field.endBatchEdit()
        field.redo()
        XCTAssertEqual(field.text, "ab")
        field.revert()
        field.commitText("d", newCursorPosition: 1)
        XCTAssertFalse(field.edit.canRedo)
        field.revert()
        field.reset(text: "external")
        XCTAssertFalse(field.edit.canRedo)
    }

    func testUndoAndRedoWithinBatchRebaseTheNextCommit() {
        var field = LoomFieldEditor()
        field.beginBatchEdit()
        field.commitText("a", newCursorPosition: 1)
        field.commitText("b", newCursorPosition: 1)
        field.revert()
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.redo().committed)
        XCTAssertEqual(field.text, "ab")
        field.commitText("c", newCursorPosition: 1)
        field.endBatchEdit()
        field.revert()
        XCTAssertEqual(field.text, "ab")
        field.revert()
        XCTAssertEqual(field.text, "")
        field.redo()
        field.redo()
        XCTAssertEqual(field.text, "abc")
    }

    func testBoundedHistoryRoundTrip() {
        var edit = LoomTextEdit()
        for _ in 0...LoomTextEdit.undoLimit { edit.replace(with: "x") }
        for _ in 0...LoomTextEdit.undoLimit { edit.revert() }
        XCTAssertEqual(edit.text, "x")
        for _ in 0...LoomTextEdit.undoLimit { edit.redo() }
        XCTAssertEqual(edit.length, LoomTextEdit.undoLimit + 1)
        XCTAssertEqual(edit.undoDepth, LoomTextEdit.undoLimit)
        XCTAssertFalse(edit.canRedo)
    }
}
