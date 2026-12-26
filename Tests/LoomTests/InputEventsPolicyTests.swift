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
}
