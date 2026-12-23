import XCTest
@testable import LoomUI

final class CheckboxStateTests: XCTestCase {
    func testTheFirstValueAppearsAtOnceAndLaterOnesMove() {
        var state = LoomCheckboxState()
        XCTAssertEqual(state.configure(true, isMoving: { false }), .instant)
        XCTAssertEqual(state.opacity, 1)
        XCTAssertNil(state.configure(true, isMoving: { true }))
        XCTAssertEqual(state.configure(false, isMoving: { false }), .play)
        XCTAssertEqual(state.opacity, 0)
        XCTAssertEqual(state.configure(true, isMoving: { true }), .redirect)
        XCTAssertEqual(state.select(false, animated: false, isMoving: { true }), .instant)
    }

    func testAReusedCheckboxStartsAgainAndKeepsItsPivot() {
        var state = LoomCheckboxState()
        _ = state.configure(true, isMoving: { false })
        XCTAssertTrue(state.move(pivot: CGPoint(x: 3, y: 4)))
        XCTAssertFalse(state.move(pivot: CGPoint(x: 3, y: 4)))
        state.reset()
        XCTAssertEqual(state.pivot, CGPoint(x: 3, y: 4))
        XCTAssertFalse(state.selected)
        XCTAssertEqual(state.configure(true, isMoving: { true }), .instant)
    }
}
