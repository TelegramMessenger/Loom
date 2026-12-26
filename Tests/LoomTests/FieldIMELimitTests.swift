import XCTest
import LoomCore

final class FieldIMELimitTests: XCTestCase {
    func testLocalizedDigitsKeepTheSuffixAndUndoWhenTheMarkEndsOrMoves() {
        var field = LoomFieldEditor(text: "19", limit: 4)
        field.edit.allow = "[0-9]"
        field.setSelection(utf16Start: 1, utf16End: 1)
        field.setComposingText("𝟚۳４", newCursorPosition: 1)
        XCTAssertEqual(field.markedText, "𝟚۳４")
        field.setSelection(utf16Start: 4, utf16End: 3)
        for move in [false, true] {
            var editor = field
            if move { editor.setComposingRegion(utf16Start: 5, utf16End: 6) }
            else { editor.finishComposingText() }
            XCTAssertEqual(editor.text, "1239")
            XCTAssertEqual(editor.markedText, move ? "9" : nil)
            XCTAssertEqual(editor.edit.anchor, 3)
            XCTAssertEqual(editor.edit.caret, 2)
            editor.finishComposingText()
            XCTAssertEqual(editor.edit.undoDepth, 1)
            editor.revert()
            XCTAssertEqual(editor.text, "19")
            XCTAssertEqual(editor.edit.caret, 1)
        }
    }

    func testPinyinPreeditExceedsLimitUntilCommit() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        let composed = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        XCTAssertTrue(composed.textChanged)
        XCTAssertTrue(composed.markedChanged)
        XCTAssertFalse(composed.committed)
        XCTAssertEqual(field.text, "abzhong")
        XCTAssertEqual(field.markedText, "zhong")
        XCTAssertEqual(field.caret, 7)
        XCTAssertEqual(field.utf16Marked, LoomUTF16Range(start: 2, end: 7))
        XCTAssertEqual(field.commitCount, 0)

        let committed = field.commitText("中", newCursorPosition: 1, session: 1)
        XCTAssertTrue(committed.committed)
        XCTAssertEqual(field.text, "ab中")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.caret, 3)
        XCTAssertEqual(field.text.count, 3)
        XCTAssertEqual(field.commitCount, 1)
    }

    func testFullCapacityKeepsDraftVisibleThenTrimsOnFinish() {
        var field = LoomFieldEditor(text: "a", limit: 1, sessionID: 1)
        _ = field.setComposingText("ni", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "ani")
        XCTAssertEqual(field.markedText, "ni")
        XCTAssertEqual(field.caret, 3)
        XCTAssertEqual(field.edit.undoDepth, 0)

        let finished = field.finishComposingText(session: 1)
        XCTAssertTrue(finished.committed)
        XCTAssertEqual(field.text, "a")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.caret, 1)
        XCTAssertEqual(field.edit.undoDepth, 0)
        XCTAssertFalse(field.edit.revertible)
    }

    func testTheLimitAndUndoAtEachCommitPath() {
        enum Path { case commit, replace, finish, convert }
        for path in [Path.commit, .replace, .finish, .convert] {
            var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
            switch path {
            case .commit: field.commitText("zhong", newCursorPosition: 1, session: 1)
            case .replace: field.replaceText(utf16Start: 2, utf16End: 2, text: "zhong", newCursorPosition: 1, session: 1)
            case .finish, .convert:
                field.setComposingText("zhong", newCursorPosition: 1, session: 1)
                if path == .finish { field.finishComposingText(session: 1) }
                else { field.commitText("中", newCursorPosition: 1, session: 1) }
            }
            XCTAssertEqual(field.text, path == .convert ? "ab中" : "abz")
            XCTAssertNil(field.marked)
            XCTAssertEqual(field.caret, 3)
            XCTAssertEqual(field.edit.undoDepth, 1)
            field.revert()
            XCTAssertEqual(field.text, "ab")
            XCTAssertEqual(field.caret, 2)
            XCTAssertNil(field.marked)
        }
    }

    func testComposingOverSelectionKeepsFullDraftThenCommitFits() {
        var field = LoomFieldEditor(text: "hello", limit: 4, sessionID: 1)
        _ = field.setSelection(utf16Start: 1, utf16End: 4, session: 1)
        _ = field.setComposingText("ijk", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "hijko")
        XCTAssertEqual(field.markedText, "ijk")
        XCTAssertEqual(field.utf16Marked, LoomUTF16Range(start: 1, end: 4))
        _ = field.commitText("XY", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "hXYo")
        XCTAssertEqual(field.text.count, 4)
        XCTAssertNil(field.marked)
    }

    func testComposingInTheMiddleKeepsSuffixAndTrimsOnFinish() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        _ = field.setSelection(utf16Start: 1, utf16End: 1, session: 1)
        _ = field.setComposingText("xyz", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "axyzb")
        XCTAssertEqual(field.markedText, "xyz")
        XCTAssertEqual(field.caret, 4)
        _ = field.finishComposingText(session: 1)
        XCTAssertEqual(field.text, "axb")
        XCTAssertEqual(field.caret, 2)
    }

    func testEmptyComposingCancelsOverLimitDraftWithoutUndo() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "abzhong")
        XCTAssertFalse(field.setComposingText("", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(field.commitCount, 0)
        XCTAssertEqual(field.text, "ab")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.caret, 2)
        XCTAssertEqual(field.edit.undoDepth, 0)
    }

    func testCursorPositionsStayInsideUntruncatedPreedit() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 7, end: 7))

        _ = field.setComposingText("zhong", newCursorPosition: 0, session: 1)
        XCTAssertEqual(field.text, "abzhong")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 2, end: 2))

        _ = field.setComposingText("zhong", newCursorPosition: -1, session: 1)
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 1, end: 1))

        var trailing = LoomFieldEditor(text: "ab!", limit: 3, sessionID: 1)
        _ = trailing.setSelection(utf16Start: 2, utf16End: 2, session: 1)
        _ = trailing.setComposingText("zhong", newCursorPosition: 2, session: 1)
        XCTAssertEqual(trailing.text, "abzhong!")
        XCTAssertEqual(trailing.markedText, "zhong")
        XCTAssertEqual(trailing.utf16Selection, LoomUTF16Range(start: 8, end: 8))
    }

    func testCJKCommitFitsWholeCharacters() {
        var field = LoomFieldEditor(text: "あ", limit: 2, sessionID: 1)
        _ = field.setComposingText("にほん", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "あにほん")
        XCTAssertEqual(field.markedText, "にほん")
        _ = field.commitText("日本", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "あ日")
        XCTAssertEqual(field.text.count, 2)
        XCTAssertEqual(field.caret, 2)
    }

    func testEmojiGraphemePreeditIsNotSplitBeforeCommit() {
        var field = LoomFieldEditor(text: "a", limit: 2, sessionID: 1)
        _ = field.setComposingText("👍🏽x", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "a👍🏽x")
        XCTAssertEqual(field.markedText, "👍🏽x")
        XCTAssertEqual(field.text.count, 3)
        _ = field.commitText("👨‍👩‍👧‍👦!", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "a👨‍👩‍👧‍👦")
        XCTAssertEqual(field.text.count, 2)
        XCTAssertEqual(field.utf16Count, 1 + 11)
    }

    func testCombiningMarkJoinsDuringOverLimitPreeditAndCommit() {
        var field = LoomFieldEditor(text: "e", limit: 1, sessionID: 1)
        _ = field.setComposingText("\u{301}x", newCursorPosition: 1, session: 1)
        XCTAssertEqual(Array(field.text.utf16), [0x65, 0x301, 0x78])
        XCTAssertEqual(field.markedText, "\u{301}x")
        _ = field.finishComposingText(session: 1)
        XCTAssertEqual(Array(field.text.utf16), [0x65, 0x301])
        XCTAssertEqual(field.text.count, 1)
        XCTAssertNil(field.marked)
    }

    func testReplaceTextAfterOverLimitPreeditTrimsThenReplaces() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        _ = field.replaceText(utf16Start: 0, utf16End: 1, text: "x", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "xbz")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.text.count, 3)
    }

    func testReplaceTextKeepsItsTargetWhenThePreeditIsTrimmed() {
        var field = LoomFieldEditor(text: "abcd", limit: 5, sessionID: 1)
        _ = field.setSelection(utf16Start: 2, utf16End: 2, session: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        _ = field.replaceText(utf16Start: 7, utf16End: 9, text: "x", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "abzx")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 4, end: 4))
    }

    func testMovingTheComposingRegionTrimsThePreeditItLeaves() {
        var field = LoomFieldEditor(text: "abcd", limit: 5, sessionID: 1)
        _ = field.setSelection(utf16Start: 2, utf16End: 2, session: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        _ = field.setComposingRegion(utf16Start: 0, utf16End: 7, session: 1)
        XCTAssertEqual(field.text, "abzhongcd")
        XCTAssertEqual(field.markedText, "abzhong")

        _ = field.setComposingRegion(utf16Start: 7, utf16End: 9, session: 1)
        XCTAssertEqual(field.text, "abzcd")
        XCTAssertEqual(field.markedText, "cd")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 3, end: 3))
        _ = field.finishComposingText(session: 1)
        XCTAssertEqual(field.text.count, 5)
    }

    func testSessionEndTrimsOverLimitPreedit() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        let ended = field.endSession()
        XCTAssertTrue(ended.textChanged)
        XCTAssertTrue(ended.selectionChanged)
        XCTAssertTrue(ended.markedChanged)
        XCTAssertTrue(ended.committed)
        XCTAssertEqual(field.text, "abz")
        XCTAssertEqual(field.caret, 3)
        XCTAssertNil(field.marked)
        XCTAssertFalse(field.endSession().anyChange)
        XCTAssertEqual(field.commitCount, 1)
    }

    func testUpdatingPreeditKeepsGrowingPastTheLimit() {
        var field = LoomFieldEditor(limit: 2, sessionID: 1)
        for step in ["n", "ni", "nih", "niha", "nihao"] {
            _ = field.setComposingText(step, newCursorPosition: 1, session: 1)
            XCTAssertEqual(field.text, step)
            XCTAssertEqual(field.markedText, step)
            XCTAssertEqual(field.commitCount, 0)
        }
        _ = field.commitText("你好", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "你好")
        XCTAssertEqual(field.text.count, 2)
    }

    func testUnlimitedFieldKeepsCommittedPreedit() {
        var field = LoomFieldEditor(text: "ab", limit: 0, sessionID: 1)
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "abzhong")
        _ = field.finishComposingText(session: 1)
        XCTAssertEqual(field.text, "abzhong")
        XCTAssertNil(field.marked)
    }

    func testComposingRegionFinishTrimsMarkedOverflow() {
        var field = LoomFieldEditor(text: "abcdef", limit: 3, sessionID: 1)
        _ = field.setComposingRegion(utf16Start: 0, utf16End: 6, session: 1)
        XCTAssertEqual(field.markedText, "abcdef")
        _ = field.finishComposingText(session: 1)
        XCTAssertEqual(field.text, "abc")
        XCTAssertNil(field.marked)
        XCTAssertEqual(field.caret, 3)
    }

    func testFlagEmojiCommitDoesNotSplitRegionalIndicators() {
        var field = LoomFieldEditor(limit: 1, sessionID: 1)
        _ = field.setComposingText("riri", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.markedText, "riri")
        _ = field.commitText("🇯🇵", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "🇯🇵")
        XCTAssertEqual(field.text.count, 1)
        XCTAssertEqual(field.utf16Count, 4)
    }

    func testBatchCommitOfOverLimitPreeditIsOneUndoStep() {
        var field = LoomFieldEditor(text: "ab", limit: 3, sessionID: 1)
        XCTAssertTrue(field.beginBatchEdit(session: 1))
        _ = field.setComposingText("zhong", newCursorPosition: 1, session: 1)
        _ = field.commitText("中", newCursorPosition: 1, session: 1)
        XCTAssertTrue(field.endBatchEdit(session: 1).committed)
        XCTAssertEqual(field.text, "ab中")
        XCTAssertEqual(field.edit.undoDepth, 1)
        _ = field.revert()
        XCTAssertEqual(field.text, "ab")
    }
}
