@testable import LoomCoreAnimation
import LoomGeometry
import XCTest
@testable import LoomUI

final class FireTimerSparksPlanTests: XCTestCase {
    func testOpacityAndDrawRules() {
        let spark = LoomFireTimerSpark(position: .zero, velocity: .zero, birth: 0, lifetime: 2)
        XCTAssertEqual(spark.opacity(at: 0), 1, accuracy: 0.0001)
        XCTAssertEqual(spark.opacity(at: 1), 0.25, accuracy: 0.0001)
        XCTAssertEqual(spark.opacity(at: 3), 0, accuracy: 0.0001)
        XCTAssertTrue(LoomFireTimerSparksPlan.shouldDraw(atStartupClamp: false, wasAtStartupClamp: true, isBlank: false))
        XCTAssertTrue(LoomFireTimerSparksPlan.shouldDraw(atStartupClamp: true, wasAtStartupClamp: false, isBlank: false))
        XCTAssertTrue(LoomFireTimerSparksPlan.shouldDraw(atStartupClamp: true, wasAtStartupClamp: true, isBlank: true))
        XCTAssertFalse(LoomFireTimerSparksPlan.shouldDraw(atStartupClamp: true, wasAtStartupClamp: true, isBlank: false))
    }
}
