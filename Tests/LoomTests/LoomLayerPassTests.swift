import XCTest
@testable import LoomCore

final class LoomLayerPassTests: XCTestCase {
    func testTargetsOnlyLivePathsRequiresAStillParent() {
        XCTAssertTrue(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 0.5, delay: 0, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0.1, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: true, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: true, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: true, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: false, masked: true))
    }

    func testCanSpliceRequiresAStillCachedLayerWithUnchangedOpacity() {
        XCTAssertTrue(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: true, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: true, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: true, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: true, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: true, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: true, redrawn: false, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: true, opacity: 1, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 0.5, emittedOpacity: 1, cached: true))
        XCTAssertFalse(LoomLayerPass.canSplice(dirty: false, stale: false, animated: false, holdsMotion: false, hostedGlass: false, hidden: false, redrawn: false, opacity: 1, emittedOpacity: 1, cached: false))
    }
}
