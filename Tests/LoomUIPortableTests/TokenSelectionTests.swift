import LoomCore
@testable import LoomUI
import XCTest

final class TokenSelectionTests: XCTestCase {
    private func tokens(_ ids: Int64...) -> [LoomInputToken] { ids.map { LoomInputToken(id: $0, title: "T\($0)") } }

    private func step(_ key: LoomTokenStep.Key?, _ selected: Int?, of count: Int, text: NSRange = NSRange(location: 0, length: 0), enabled: Bool = true,
                      removesAtStart: Bool = false) -> LoomTokenStep {
        LoomTokenStep(key, enabled: enabled, text: text, selected: selected, count: count, removesAtStart: removesAtStart)
    }

    func testArrowsWalkTheTokensAndReturnToTheText() {
        XCTAssertEqual(step(.left, nil, of: 3).action, .select(2))
        XCTAssertEqual(step(.left, 2, of: 3).action, .select(1))
        XCTAssertEqual(step(.left, 0, of: 3).action, .select(0))
        XCTAssertEqual(step(.left, nil, of: 0).action, .keep)
        XCTAssertEqual(step(.right, 1, of: 3).action, .select(2))
        XCTAssertEqual(step(.right, 2, of: 3).action, .edit)
        XCTAssertTrue(step(.left, nil, of: 0).handled && step(.right, 2, of: 3).handled)
        XCTAssertFalse(step(.right, nil, of: 3).handled)
        XCTAssertEqual(step(.right, nil, of: 3).action, .keep)
    }

    func testBackspaceSelectsTheLastTokenBeforeItRemovesOne() {
        XCTAssertEqual(step(.deleteBackward, nil, of: 2).action, .select(1))
        XCTAssertEqual(step(.deleteBackward, 1, of: 2).action, .remove(1))
        XCTAssertEqual(step(.deleteBackward, nil, of: 0, removesAtStart: true).action, .removeAtStart)
        XCTAssertTrue(step(.deleteBackward, nil, of: 0, removesAtStart: true).handled)
        XCTAssertFalse(step(.deleteBackward, nil, of: 0).handled)
        XCTAssertEqual(LoomTokenStep.afterRemoving(0, count: 2), .select(0))
        XCTAssertEqual(LoomTokenStep.afterRemoving(2, count: 2), .edit)
        XCTAssertEqual(LoomTokenStep.afterRemoving(3, count: 2), .select(1))
        XCTAssertEqual(LoomTokenStep.afterRemoving(1, count: 0), .edit)
    }

    func testTextUnderTheCaretComesFirst() {
        let selectedText = step(.deleteBackward, 1, of: 2, text: NSRange(location: 0, length: 3))
        XCTAssertEqual(selectedText.action, .select(nil))
        XCTAssertFalse(selectedText.handled)
        let inside = step(.left, 1, of: 2, text: NSRange(location: 2, length: 0))
        XCTAssertEqual(inside.action, .keep)
        XCTAssertFalse(inside.handled)
        XCTAssertFalse(step(nil, 1, of: 2).handled)
    }

    func testADisabledFieldAndReturnSwallowTheKey() {
        for key in [LoomTokenStep.Key.left, .right, .deleteBackward, nil] {
            let step = step(key, 0, of: 2, text: NSRange(location: 1, length: 1), enabled: false, removesAtStart: true)
            XCTAssertEqual(step.action, .keep)
            XCTAssertTrue(step.handled)
        }
        XCTAssertTrue(step(.insertNewline, nil, of: 0, text: NSRange(location: 4, length: 2)).handled)
        XCTAssertEqual(step(.insertNewline, nil, of: 0, text: NSRange(location: 4, length: 2)).action, .keep)
    }

    func testAListChangeSeparatesRemovedAddedAndRearrangedTokens() {
        XCTAssertEqual(LoomTokenChange.removed(from: tokens(1, 2, 3), to: tokens(3, 4)), tokens(1, 2))
        XCTAssertEqual(LoomTokenChange(from: tokens(3), to: tokens(3, 4)).added, tokens(4))
        XCTAssertFalse(LoomTokenChange(from: tokens(3), to: tokens(3, 4)).rearranged)
        XCTAssertTrue(LoomTokenChange(from: tokens(1, 2), to: tokens(1, 3, 2)).rearranged)
        XCTAssertTrue(LoomTokenChange(from: tokens(1, 2), to: tokens(2, 1)).rearranged)
        XCTAssertTrue(LoomTokenChange(from: tokens(1), to: [LoomInputToken(id: 1, title: "New")]).rearranged)
        XCTAssertFalse(LoomTokenChange(from: tokens(1, 2), to: tokens(1, 2)).rearranged)
        XCTAssertFalse(LoomTokenChange(from: tokens(1, 2), to: tokens(2)).rearranged)
        XCTAssertFalse(LoomTokenChange(from: tokens(2, 2), to: [LoomInputToken(id: 2, title: "A"), LoomInputToken(id: 2, title: "B")]).rearranged)
        XCTAssertFalse(LoomTokenChange(from: [], to: tokens(2, 2)).rearranged)
    }

    func testTokensComeFromRecordsAndPlainValues() {
        let list = LoomInputToken.list(.list([.record(["id": .int(7), "title": .string("Ann")]), .record(["name": .string("Bob")]), .string("Cid")]))
        XCTAssertEqual(list, [LoomInputToken(id: 7, title: "Ann"), LoomInputToken(id: 1, title: "Bob"), LoomInputToken(id: 2, title: "Cid")])
        XCTAssertEqual(LoomInputToken.list(.null), [])
    }

    func testTheFieldReportsEachChangeOnce() {
        var state = LoomTokenFieldState()
        XCTAssertTrue(state.typed("a"))
        XCTAssertFalse(state.typed("a"))
        let list = Value.list([.record(["id": .int(1), "title": .string("T1")]), .record(["id": .int(2), "title": .string("T2")])])
        XCTAssertEqual(state.update(tokens: list), tokens(1, 2))
        XCTAssertNil(state.update(tokens: list))
        XCTAssertEqual(state.removed(leaving: tokens(2)), tokens(1))
        XCTAssertEqual(state.removed(leaving: tokens(2)), [])
        XCTAssertEqual(state.update(tokens: list), tokens(1, 2))
        XCTAssertNil(state.update(failed: .null))
        XCTAssertEqual(state.update(failed: .list([.int(2), .string("x")])), [2])
        XCTAssertNil(state.update(failed: .list([.int(2)])))
        XCTAssertEqual(state.update(failed: .list([])), [])
    }

    func testTheBoundTextWinsAndAQueryClearedByATokenIsReported() {
        var state = LoomTokenFieldState()
        XCTAssertEqual(state.update(text: "ann", shown: ""), .show)
        XCTAssertEqual(state.update(text: "ann", shown: "ann"), .none)
        XCTAssertEqual(state.update(text: "ann", shown: ""), .report)
        XCTAssertTrue(state.typed(""))
        XCTAssertEqual(state.update(text: "", shown: ""), .none)
        XCTAssertEqual(state.update(text: "bob", shown: "bob"), .none)
    }
}
