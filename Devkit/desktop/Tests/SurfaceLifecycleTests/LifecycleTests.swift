import CLoomHost
import XCTest

final class SurfaceLifecycleTests: XCTestCase {
    func testResizeMinimizeRestoreAndLostSurface() {
        XCTAssertTrue(loom_host_lifecycle())
    }
}
