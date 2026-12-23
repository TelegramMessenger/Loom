import Foundation
@testable import LoomCoreAnimation
import XCTest

final class ViewChangeTests: XCTestCase {
    func testAMoveStartsWhereTheViewIsShown() {
        let rest = CGPoint(x: 10, y: 20), shown = CGPoint(x: 14, y: 26)
        func start(animated: Bool, keeps: Bool, moving: Bool, shown: CGPoint?) -> CGPoint? {
            LoomViewChange.origin(rest, animated: animated, keepsMoving: keeps, isMoving: moving) { shown }
        }
        XCTAssertEqual(start(animated: true, keeps: false, moving: false, shown: shown), rest)
        XCTAssertEqual(start(animated: true, keeps: false, moving: true, shown: shown), shown)
        XCTAssertEqual(start(animated: true, keeps: false, moving: true, shown: nil), rest)
        XCTAssertNil(start(animated: false, keeps: false, moving: true, shown: shown))
        XCTAssertNil(start(animated: false, keeps: true, moving: false, shown: shown))
        XCTAssertEqual(start(animated: false, keeps: true, moving: true, shown: shown), shown)
    }

    func testARestingViewIsNotAskedWhereItIsShown() {
        var asked = 0
        _ = LoomViewChange.origin(.zero, animated: true, keepsMoving: true, isMoving: false) { asked += 1; return nil }
        XCTAssertEqual(asked, 0)
    }

    func testAChangeOfHeightAloneAnimatesTheHeight() {
        let bounds = CGRect(x: 3, y: 4, width: 100, height: 40)
        XCTAssertEqual(LoomViewChange.size(bounds, to: CGSize(width: 100, height: 60), shown: nil), .height(from: 40, to: 60))
        XCTAssertEqual(LoomViewChange.size(bounds, to: CGSize(width: 100, height: 60), shown: CGSize(width: 100, height: 52)), .height(from: 52, to: 60))
        XCTAssertEqual(LoomViewChange.size(bounds, to: CGSize(width: 100, height: 60), shown: CGSize(width: 90, height: 52)),
                       .bounds(from: CGRect(x: 3, y: 4, width: 90, height: 52), to: CGRect(x: 0, y: 0, width: 100, height: 60)))
        XCTAssertEqual(LoomViewChange.size(bounds, to: CGSize(width: 120, height: 40), shown: nil), .bounds(from: bounds, to: CGRect(x: 0, y: 0, width: 120, height: 40)))
    }

    func testTheCompletionFollowsTheSizeWhenItChanges() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 40)
        XCTAssertEqual(LoomViewChange.frame(frame, to: frame, animated: true), .none)
        XCTAssertEqual(LoomViewChange.frame(frame, to: frame.offsetBy(dx: 5, dy: 0), animated: false), .jump)
        XCTAssertEqual(LoomViewChange.frame(frame, to: frame.offsetBy(dx: 5, dy: 0), animated: true), .run(completesWithSize: false))
        XCTAssertEqual(LoomViewChange.frame(frame, to: CGRect(x: 5, y: 0, width: 100, height: 50), animated: true), .run(completesWithSize: true))
    }

    func testAChangeWithoutAnAnimationCompletesAtOnce() {
        XCTAssertTrue(LoomViewChange.completesNow(animated: false, hasLayer: true))
        XCTAssertTrue(LoomViewChange.completesNow(animated: true, hasLayer: false))
        XCTAssertFalse(LoomViewChange.completesNow(animated: true, hasLayer: true))
    }
}
