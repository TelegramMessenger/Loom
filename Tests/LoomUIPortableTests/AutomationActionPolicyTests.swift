import XCTest
@testable import LoomUI

final class AutomationActionPolicyTests: XCTestCase {
    func testAllMoveDecisions() {
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: true, busy: false, hasRow: true, from: 0, range: 0...2, index: 1), .failure("a drag is in progress"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: true, hasRow: true, from: 0, range: 0...2, index: 1), .failure("it is busy"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: false, from: nil, range: nil, index: 1), .failure("neither it nor a row around it is in a loop with .onMove { … }"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: true, from: nil, range: nil, index: 1), .failure("its row is not realised; scroll(…) to it first"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: true, from: 0, range: nil, index: 1), .failure("its row cannot move (.moveDisabled)"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: true, from: 0, range: 0...1, index: 2), .failure("index 2 is outside 0…1, where its row can move"))
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: true, from: 1, range: 0...2, index: 1), .noChange)
        XCTAssertEqual(AutomationActionPolicy.moveDecision(reordering: false, busy: false, hasRow: true, from: 0, range: 0...2, index: 1), .proceed)
    }

    func testTypeSelectAndPin() {
        XCTAssertTrue(AutomationActionPolicy.canType(visible: true, disabled: false, isTextField: true, hasBindingOrChange: true))
        XCTAssertFalse(AutomationActionPolicy.canType(visible: false, disabled: false, isTextField: true, hasBindingOrChange: true))
        XCTAssertFalse(AutomationActionPolicy.canType(visible: true, disabled: true, isTextField: true, hasBindingOrChange: true))
        XCTAssertFalse(AutomationActionPolicy.canType(visible: true, disabled: false, isTextField: false, hasBindingOrChange: true))
        XCTAssertFalse(AutomationActionPolicy.canType(visible: true, disabled: false, isTextField: true, hasBindingOrChange: false))
        XCTAssertTrue(AutomationActionPolicy.canSelect(isSegments: true, disabled: false, busy: false))
        XCTAssertFalse(AutomationActionPolicy.canSelect(isSegments: false, disabled: false, busy: false))
        XCTAssertFalse(AutomationActionPolicy.canSelect(isSegments: true, disabled: true, busy: false))
        XCTAssertFalse(AutomationActionPolicy.canSelect(isSegments: true, disabled: false, busy: true))
        XCTAssertEqual(AutomationActionPolicy.pinShift([1, 2, 3]), 6)
    }
}
