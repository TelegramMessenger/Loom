import XCTest
@testable import LoomGeometry

final class MirrorPaneTests: XCTestCase {
    func testCleanCachedPaneCanReuse() {
        XCTAssertTrue(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                              opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
    }

    func testDirtyAnimatedOrSurfacePanesAreWalked() {
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: true, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: true, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: true, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: true, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: true, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: true,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 0.5, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: false, surface: false, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: true, delay: 0, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0.1, projects: false))
        XCTAssertFalse(LoomMirrorPane.canReuse(dirty: false, stale: false, animated: false, hostedGlass: false, redrawn: false, hidden: false,
                                               opacity: 1, emittedOpacity: 1, cached: true, surface: false, delay: 0, projects: true))
    }

    func testSurfaceSeedAndCatchUp() {
        XCTAssertFalse(LoomMirrorPane.surfaceChanged(previous: 4, current: 4))
        XCTAssertTrue(LoomMirrorPane.surfaceChanged(previous: 4, current: 5))
        XCTAssertFalse(LoomMirrorPane.needsCatchUp(emittedFrame: 8, sequence: 9))
        XCTAssertTrue(LoomMirrorPane.needsCatchUp(emittedFrame: 7, sequence: 9))
        XCTAssertTrue(LoomMirrorPane.needsCatchUp(emittedFrame: 9, sequence: 9))
    }
}
