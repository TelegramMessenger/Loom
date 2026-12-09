import XCTest
import Foundation
@testable import LoomUICore

final class TouchProjectionTests: XCTestCase {
    private let lnRate = log(0.998)

    func testProjectsForwardByAnalyticDecayIntegral() {
        XCTAssertEqual(LoomTouchProjection.target(offset: 100, velocity: 2.0, lnRate: lnRate),
                       1094.005, accuracy: 0.01)
    }

    func testNegativeVelocityProjectsBackward() {
        XCTAssertEqual(LoomTouchProjection.target(offset: 100, velocity: -2.0, lnRate: lnRate),
                       -894.005, accuracy: 0.01)
    }

    func testBelowVelocityFloorReturnsOffsetUnchanged() {
        XCTAssertEqual(LoomTouchProjection.target(offset: 100, velocity: 0.005, lnRate: lnRate),
                       100, accuracy: 1e-9)
    }
}
