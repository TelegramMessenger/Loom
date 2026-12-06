import XCTest
import LoomUIWindows
import UWP

final class CompositionThreadTests: XCTestCase {
    func testACompositorStartsOnTheTestThread() throws {
        let thread = try LoomCompositionThread()
        let visual = try thread.compositor.createContainerVisual()
        XCTAssertNotNil(visual)
        XCTAssertNotNil(try DispatcherQueue.getForCurrentThread())
    }
}
