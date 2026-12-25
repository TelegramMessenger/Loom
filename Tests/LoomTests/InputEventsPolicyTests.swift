import XCTest
@testable import LoomCore
@testable import LoomCoreAnimation

final class InputEventsPolicyTests: XCTestCase {
    func testEventKindTableAndUnknownFallback() {
        XCTAssertEqual(LoomInputEventsPolicy.kindCode(rawValue: 1), LoomEventKind.primaryDown.rawValue)
        XCTAssertEqual(LoomInputEventsPolicy.kindCode(rawValue: 6), LoomEventKind.primaryDragged.rawValue)
        XCTAssertEqual(LoomInputEventsPolicy.kindCode(rawValue: 22), LoomEventKind.scroll.rawValue)
        XCTAssertEqual(LoomInputEventsPolicy.kindCode(rawValue: 34), LoomEventKind.pressure.rawValue)
        XCTAssertEqual(LoomInputEventsPolicy.kindCode(rawValue: 999), LoomEventKind.other.rawValue)
        XCTAssertEqual(Set(LoomInputEventsPolicy.eventTypes(for: [LoomEventKind.primaryDown.rawValue, LoomEventKind.scroll.rawValue, LoomEventKind.keyDown.rawValue])), [1, 22, 10])
    }

    func testRawScrollDeltaUsesCoreGraphicsValuesOrFallback() {
        XCTAssertEqual(LoomInputEventsPolicy.rawScrollDelta(axis2: 4, axis1: -5, count: 2, fallbackX: 1, fallbackY: 2).x, 4)
        XCTAssertEqual(LoomInputEventsPolicy.rawScrollDelta(axis2: 4, axis1: -5, count: 2, fallbackX: 1, fallbackY: 2).y, -5)
        XCTAssertEqual(LoomInputEventsPolicy.rawScrollDelta(axis2: nil, axis1: nil, count: nil, fallbackX: 1, fallbackY: 2).x, 1)
        XCTAssertEqual(LoomInputEventsPolicy.rawScrollDelta(axis2: nil, axis1: nil, count: nil, fallbackX: 1, fallbackY: 2).count, 0)
    }

    func testCaptureRestoreAndLossRules() {
        XCTAssertTrue(LoomInputEventsPolicy.restoresMouseMovedEvents(wasDisabled: true))
        XCTAssertFalse(LoomInputEventsPolicy.restoresMouseMovedEvents(wasDisabled: false))
        XCTAssertTrue(LoomInputEventsPolicy.losesCapture(windowResignedKey: true, sheetWillBegin: false, windowWillClose: false, windowMiniaturized: false, windowVisible: true, applicationResigned: false, applicationWillTerminate: false))
        XCTAssertTrue(LoomInputEventsPolicy.losesCapture(windowResignedKey: false, sheetWillBegin: false, windowWillClose: false, windowMiniaturized: false, windowVisible: false, applicationResigned: false, applicationWillTerminate: false))
        XCTAssertFalse(LoomInputEventsPolicy.losesCapture(windowResignedKey: false, sheetWillBegin: false, windowWillClose: false, windowMiniaturized: false, windowVisible: true, applicationResigned: false, applicationWillTerminate: false))
    }
}
