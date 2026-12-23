import LoomCoreAnimation
import XCTest

final class FrameSubscriptionTests: XCTestCase {
    func testFirstTickIsAcceptedWithZeroDelta() {
        var subscription = LoomFrameSubscription(interval: 1.0 / 60)
        XCTAssertEqual(subscription.tick(at: 10), 0)
        XCTAssertEqual(subscription.last, 10)
    }

    func testTicksFasterThanTheIntervalAreSkipped() {
        var subscription = LoomFrameSubscription(interval: 0.1)
        _ = subscription.tick(at: 100)
        XCTAssertNil(subscription.tick(at: 100.05))
        XCTAssertEqual(subscription.last, 100)
    }

    func testDeltaSpansSkippedTicks() throws {
        var subscription = LoomFrameSubscription(interval: 0.1)
        _ = subscription.tick(at: 100)
        XCTAssertNil(subscription.tick(at: 100.04))
        XCTAssertNil(subscription.tick(at: 100.08))
        XCTAssertEqual(try XCTUnwrap(subscription.tick(at: 100.2)), 0.2, accuracy: 1e-9)
        XCTAssertEqual(subscription.last, 100.2)
    }

    func testZeroIntervalNeverSkips() {
        var subscription = LoomFrameSubscription(interval: 0)
        _ = subscription.tick(at: 5)
        XCTAssertEqual(subscription.tick(at: 5), 0)
        XCTAssertEqual(subscription.tick(at: 5), 0)
    }

    func testResetMovesTheClock() throws {
        var subscription = LoomFrameSubscription(interval: 0.1)
        subscription.reset(at: 5)
        XCTAssertNil(subscription.tick(at: 5.01))
        XCTAssertEqual(try XCTUnwrap(subscription.tick(at: 5.2)), 0.2, accuracy: 1e-9)
    }

    func testZeroTimeKeepsTheFirstDeltaZero() {
        var subscription = LoomFrameSubscription(interval: 0.1)
        XCTAssertEqual(subscription.tick(at: 0), 0)
        XCTAssertEqual(subscription.last, 0)
        XCTAssertEqual(subscription.tick(at: 1), 0)
        XCTAssertEqual(subscription.tick(at: 2), 1)
    }
}
