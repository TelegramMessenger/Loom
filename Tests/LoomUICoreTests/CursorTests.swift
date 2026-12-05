import LoomUICore
import XCTest

final class CursorTests: XCTestCase {
    func testDocumentNamesAreTheRawValuesAndTwoAliases() {
        for cursor in LoomCursor.allCases {
            XCTAssertEqual(LoomCursor(named: cursor.rawValue), cursor)
        }
        XCTAssertEqual(LoomCursor(named: "pointer"), .pointingHand)
        XCTAssertEqual(LoomCursor(named: "text"), .iBeam)
    }

    func testOtherNamesAreNoCursor() {
        XCTAssertNil(LoomCursor(named: ""))
        XCTAssertNil(LoomCursor(named: "unknown"))
        XCTAssertNil(LoomCursor(named: "PointingHand"))
    }
}
