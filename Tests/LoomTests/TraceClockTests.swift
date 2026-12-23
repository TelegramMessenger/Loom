import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif
@testable import LoomCore

final class TraceClockTests: XCTestCase {
    func testOriginIsOnTheUptimeClock() {
        let origin = LoomTraceClock.origin
        let now = Double(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000
        XCTAssertGreaterThan(origin, 0)
        XCTAssertLessThanOrEqual(origin, now)
    }

    #if canImport(QuartzCore)
    func testUptimeMatchesTheCoreAnimationMediaTime() {
        let uptime = Double(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000
        XCTAssertEqual(uptime, CACurrentMediaTime(), accuracy: 0.05)
    }
    #endif
}
