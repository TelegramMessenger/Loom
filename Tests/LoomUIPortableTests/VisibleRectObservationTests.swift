@testable import LoomUI
import XCTest

final class VisibleRectObservationTests: XCTestCase {
    func testRebuildingObserversKeepsTheLastRectUntilDetached() {
        var state = LoomVisibleRectObservation()
        let rect = CGRect(x: 0, y: 12.5, width: 200, height: 60)
        XCTAssertFalse(state.restart(attached: false, hasCallback: true))
        XCTAssertTrue(state.restart(attached: true, hasCallback: true))
        XCTAssertTrue(state.update(rect))
        XCTAssertFalse(state.update(rect))
        XCTAssertTrue(state.restart(attached: true, hasCallback: true))
        XCTAssertFalse(state.update(rect))
        XCTAssertTrue(state.update(CGRect(x: 0, y: 13, width: 200, height: 60)))
        XCTAssertTrue(state.update(CGRect(x: 0, y: 13, width: 200, height: 40)))
        XCTAssertTrue(state.update(.zero))

        for (attached, listening) in [(false, true), (true, false)] {
            XCTAssertFalse(state.restart(attached: attached, hasCallback: listening))
            XCTAssertTrue(state.restart(attached: true, hasCallback: true))
            XCTAssertTrue(state.update(.zero))
        }
    }

    func testRestartAndRemovalUnsubscribeOldObservers() {
        var state = LoomVisibleRectObservation()
        let center = NotificationCenter.default
        let source = NSObject()
        let name = Notification.Name("VisibleRectObservationTests")
        let received = expectation(description: "one notification per active observer")
        received.expectedFulfillmentCount = 2
        received.assertForOverFulfill = true
        for _ in 0..<2 {
            XCTAssertTrue(state.restart(attached: true, hasCallback: true))
            state.observers.append(center.addObserver(forName: name, object: source, queue: nil) { _ in received.fulfill() })
            center.post(name: name, object: source)
        }
        state.removeObservers()
        center.post(name: name, object: source)
        wait(for: [received], timeout: 1)
    }
}
