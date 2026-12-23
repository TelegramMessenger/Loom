import LoomCore
import XCTest
@testable import LoomUI

final class RaisedLifecycleTests: XCTestCase {
    func testRunningExitsKeepTheLayerUntilTheLongestEnds() {
        XCTAssertEqual(LoomRaisedRetirement(animation: 0.3, fade: 0.25, retiring: [], empty: true), .remove(after: 0.27))
        XCTAssertEqual(LoomRaisedRetirement(animation: 0, fade: 0.25, retiring: [0.1, 0.5], empty: false), .remove(after: 0.52))
    }

    func testOnlyAnAnimatedLayerWithContentFades() {
        XCTAssertEqual(LoomRaisedRetirement(animation: 0.3, fade: 0, retiring: [], empty: false), .fadeOut(0.3))
        XCTAssertEqual(LoomRaisedRetirement(animation: 0.3, fade: 0, retiring: [], empty: true), .removeNow)
        XCTAssertEqual(LoomRaisedRetirement(animation: 0, fade: 0, retiring: [0], empty: false), .removeNow)
    }

    func testAUsedPlaneStaysWithoutLookingAtItsContent() {
        var asked = false
        func empty() -> Bool {
            asked = true
            return true
        }
        XCTAssertEqual(LoomRaisedPrune(used: true, empty: empty(), delay: 0, tries: 20), .keep)
        XCTAssertFalse(asked)
        XCTAssertEqual(LoomRaisedPrune(used: false, empty: empty(), delay: 0, tries: 0), .remove)
        XCTAssertTrue(asked)
    }

    func testAPlaneWithLeavingContentIsCheckedAFixedNumberOfTimes() {
        XCTAssertEqual(LoomRaisedPrune(used: false, empty: false, delay: 0.25, tries: 20), .retry(after: 0.3, tries: 19))
        var checks = 0
        var tries = LoomRaisedPrune.tries
        while case let .retry(_, left) = LoomRaisedPrune(used: false, empty: false, delay: LoomRaisedPrune.retryDelay, tries: tries) {
            checks += 1
            tries = left
        }
        XCTAssertEqual(checks, 20)
    }
}
