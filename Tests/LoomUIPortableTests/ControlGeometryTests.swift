import XCTest
@testable import LoomUI

final class ControlGeometryTests: XCTestCase {
    func testDrawerReservesGapAndSlidesTowardsLeadingEdge() {
        let left = DrawerGeometry(size: CGSize(width: 300, height: 200), maximumPanelWidth: 304, minimumGap: 36, rightToLeft: false)
        XCTAssertEqual(left.panelFrame, CGRect(x: 0, y: 0, width: 264, height: 200))
        XCTAssertEqual(left.closedOffset, -264)
        let right = DrawerGeometry(size: CGSize(width: 500, height: 200), maximumPanelWidth: 304, minimumGap: 36, rightToLeft: true)
        XCTAssertEqual(right.panelFrame, CGRect(x: 196, y: 0, width: 304, height: 200))
        XCTAssertEqual(right.closedOffset, 304)
    }
}
