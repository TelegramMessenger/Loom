import LoomGeometry
import XCTest

final class EdgeInsetsTests: XCTestCase {
    func testLoomEdgeInsetsStartAtZeroAndCompareEverySide() {
        XCTAssertEqual(LoomCoreEdgeInsets(), LoomCoreEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
        let insets = LoomCoreEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        XCTAssertEqual([insets.top, insets.left, insets.bottom, insets.right], [1, 2, 3, 4])
        XCTAssertNotEqual(insets, LoomCoreEdgeInsets(top: 1, left: 2, bottom: 3, right: 5))
    }

    func testPlatformEdgeInsetsCompareEverySide() {
        let insets = PlatformEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        XCTAssertTrue(PlatformEdgeInsetsEqual(insets, PlatformEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)))
        XCTAssertFalse(PlatformEdgeInsetsEqual(insets, PlatformEdgeInsets(top: 1, left: 2, bottom: 0, right: 4)))
        XCTAssertTrue(PlatformEdgeInsetsEqual(PlatformEdgeInsets(), PlatformEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)))
    }
}
