@testable import LoomDesktop
import XCTest

final class ClockTests: XCTestCase {
    func testDelayStartsAtTheCallAfterAnIdlePeriod() {
        let clock = Clock()
        var uptime = 100.0, fired = false
        clock.uptime = { uptime }
        clock.advance(to: 1)
        uptime += 2
        clock.schedule(0.5) { fired = true }
        clock.advance(to: 3)
        XCTAssertFalse(fired)
        clock.advance(to: 3.5)
        XCTAssertTrue(fired)
    }
}
