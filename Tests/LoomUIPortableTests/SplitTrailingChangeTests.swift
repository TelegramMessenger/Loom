@testable import LoomUI
import XCTest

final class SplitTrailingChangeTests: XCTestCase {
    private func change(_ request: LoomSplitTrailingPanes.Request, _ panes: LoomSplitTrailingPanes, docked: Bool = true, slides: Bool = true) -> LoomSplitTrailingChange {
        LoomSplitTrailingChange(request, panes: panes, isDocked: { docked }, slides: { slides })
    }

    func testClosingNothingIsIgnoredAndARunningReplacementQueues() {
        XCTAssertEqual(LoomSplitTrailingPanes().step(.close, isCovered: { true }), .ignore)
        XCTAssertEqual(LoomSplitTrailingPanes().step(.other, isCovered: { true }), .change)
        XCTAssertEqual(LoomSplitTrailingPanes(isShown: true).step(.close, isCovered: { true }), .change)
        XCTAssertEqual(LoomSplitTrailingPanes(hasHiding: true).step(.close, isCovered: { true }), .change)
        let replacing = LoomSplitTrailingPanes(hasCurrent: true, hasOutgoing: true, isShown: true)
        for request in [LoomSplitTrailingPanes.Request.close, .current, .hiding, .other] {
            XCTAssertEqual(replacing.step(request, isCovered: { true }), .queue)
        }
    }

    func testClosingBehindACoveredOwnerSuspendsAndTellsThePaneOnce() {
        var panes = LoomSplitTrailingPanes(hasCurrent: true, isShown: true)
        XCTAssertEqual(panes.step(.close, isCovered: { true }), .suspend(notifies: true))
        XCTAssertEqual(panes.step(.close, isCovered: { false }), .change)
        XCTAssertEqual(panes.step(.other, isCovered: { true }), .change)
        panes.isSuspended = true
        XCTAssertEqual(panes.step(.close, isCovered: { true }), .suspend(notifies: false))
        XCTAssertTrue(change(.current, panes).resumes)
        XCTAssertFalse(change(.close, panes).resumes)
        panes.isSuspended = false
        XCTAssertFalse(change(.current, panes).resumes)
    }

    func testAnotherPaneReplacesTheCurrentOne() {
        let shown = LoomSplitTrailingPanes(hasCurrent: true, isShown: true)
        XCTAssertEqual(change(.current, shown).leaving, .stay)
        XCTAssertEqual(change(.other, shown).leaving, .replace)
        XCTAssertEqual(change(.other, shown, slides: false).leaving, .remove)
        XCTAssertEqual(change(.other, LoomSplitTrailingPanes()).leaving, .stay)
        XCTAssertEqual(change(.close, shown).leaving, .hide)
        XCTAssertEqual(change(.close, shown, docked: false).leaving, .remove)
    }

    func testAHidingPaneReturnsOrMakesRoom() {
        let hiding = LoomSplitTrailingPanes(hasHiding: true, isShown: true)
        XCTAssertTrue(change(.hiding, hiding).returnsHiding)
        XCTAssertFalse(change(.hiding, hiding).removesHiding)
        XCTAssertTrue(change(.other, hiding).removesHiding)
        XCTAssertFalse(change(.other, hiding).returnsHiding)
        XCTAssertFalse(change(.close, hiding).removesHiding)
        XCTAssertFalse(change(.other, LoomSplitTrailingPanes(hasCurrent: true)).removesHiding)
    }
}
