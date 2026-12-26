import XCTest
import LoomGeometry
@testable import LoomUI

final class WindowScalePlanTests: XCTestCase {
    func testTheMinimumFitsTheWindowAndItsScreen() {
        XCTAssertEqual(
            LoomWindowScalePlan.clampedMinimum(
                minimum: CGSize(width: 400, height: 300),
                frame: CGSize(width: 500, height: 250),
                maximum: CGSize(width: 600, height: 600),
                available: CGSize(width: 350, height: 0)
            ),
            CGSize(width: 350, height: 250)
        )
    }
}
