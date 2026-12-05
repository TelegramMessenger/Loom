import AppKit
import XCTest
@testable import LoomUI

final class CursorAppKitTests: XCTestCase {
    func testEachPublicCursorIsAppKitsOwn() {
        let expected: [(LoomCursor, NSCursor)] = [
            (.arrow, .arrow), (.pointingHand, .pointingHand), (.iBeam, .iBeam), (.iBeamVertical, .iBeamCursorForVerticalLayout),
            (.crosshair, .crosshair), (.openHand, .openHand), (.closedHand, .closedHand),
            (.resizeLeftRight, .resizeLeftRight), (.resizeUpDown, .resizeUpDown), (.resizeLeft, .resizeLeft),
            (.resizeRight, .resizeRight), (.resizeUp, .resizeUp), (.resizeDown, .resizeDown),
            (.operationNotAllowed, .operationNotAllowed), (.dragCopy, .dragCopy), (.dragLink, .dragLink),
            (.contextualMenu, .contextualMenu), (.disappearingItem, .disappearingItem),
        ]
        XCTAssertEqual(expected.count + 2, LoomCursor.allCases.count)
        for (cursor, ns) in expected {
            XCTAssertTrue(cursor.nsCursor === ns, cursor.rawValue)
        }
    }

    func testNamesResolveThroughTheSameTable() {
        XCTAssertTrue(LoomView.cursor(named: "pointer") === NSCursor.pointingHand)
        XCTAssertTrue(LoomView.cursor(named: "text") === NSCursor.iBeam)
        XCTAssertNil(LoomView.cursor(named: "unknown"))
    }
}
