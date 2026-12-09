import Dispatch
import LoomCore
import LoomUICore
import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif

final class MediaTimeTests: XCTestCase {
    func testNeverGoesBackwards() {
        var last = LoomCACurrentMediaTime()
        for _ in 0..<100_000 {
            let now = LoomCACurrentMediaTime()
            XCTAssertGreaterThanOrEqual(now, last)
            last = now
        }
    }

    func testResolvesUnderAMillisecond() {
        let start = LoomCACurrentMediaTime()
        var next = start
        while next == start {
            next = LoomCACurrentMediaTime()
        }
        XCTAssertLessThan(next - start, 0.001)
    }

    func testFollowsTheWaitsItIsGiven() {
        let start = LoomCACurrentMediaTime()
        Thread.sleep(forTimeInterval: 0.05)
        let elapsed = LoomCACurrentMediaTime() - start
        XCTAssertGreaterThanOrEqual(elapsed, 0.045)
        XCTAssertLessThan(elapsed, 1)
    }

    func testSharesTheTraceClocksTimebase() {
        let origin = LoomTraceClock.origin
        let now = LoomCACurrentMediaTime()
        XCTAssertGreaterThanOrEqual(now, origin)
        XCTAssertEqual(now, Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000, accuracy: 0.01)
    }

    #if canImport(QuartzCore)
    func testIsCoreAnimationsClock() {
        XCTAssertEqual(LoomCACurrentMediaTime(), CACurrentMediaTime(), accuracy: 0.001)
    }
    #endif
}
