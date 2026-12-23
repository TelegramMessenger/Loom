@testable import LoomCore
import XCTest

final class RaisedPlaneTests: XCTestCase {
    func testAPressPassesAHiddenOrAbandonedPlane() {
        for plane in LoomRaisedPlane.allCases {
            for hasScroll in [false, true] {
                XCTAssertEqual(plane.press(isHidden: true, isOwned: true, hasScroll: hasScroll), .passes)
                XCTAssertEqual(plane.press(isHidden: false, isOwned: false, hasScroll: hasScroll), .passes)
            }
        }
    }

    func testEachPlaneTakesAPressInItsOwnWay() {
        func press(_ plane: LoomRaisedPlane, _ hasScroll: Bool) -> LoomRaisedPlane.Press { plane.press(isHidden: false, isOwned: true, hasScroll: hasScroll) }
        XCTAssertEqual([press(.below, false), press(.below, true)], [.passes, .passes])
        XCTAssertEqual([press(.overMedia, false), press(.overMedia, true)], [.passes, .overScroll])
        XCTAssertEqual([press(.above, false), press(.above, true)], [.hostedFirst, .hostedFirst])
    }

    func testOnlyThePlaneBelowIsSilentAndFillsItsHost() {
        XCTAssertEqual(LoomRaisedPlane.allCases.map(\.answers), [false, true, true])
        XCTAssertEqual(LoomRaisedPlane.allCases.map(\.fillsHost), [true, false, false])
        XCTAssertEqual(LoomRaisedPlane.allCases.map(\.clips), [true, false, true])
    }
}
