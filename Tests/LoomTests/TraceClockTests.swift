import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif
@testable import LoomCore

final class TraceClockTests: XCTestCase {
    func testOriginIsOnTheUptimeClock() {
        let now = Double(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000
        XCTAssertGreaterThan(LoomTraceClock.origin, 0)
        XCTAssertLessThanOrEqual(LoomTraceClock.origin, now)
    }

    #if canImport(QuartzCore)
    func testUptimeMatchesTheCoreAnimationMediaTime() {
        let uptime = Double(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000
        XCTAssertEqual(uptime, CACurrentMediaTime(), accuracy: 0.05)
    }
    #endif
}
