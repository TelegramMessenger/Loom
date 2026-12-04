#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class VisibilityTests: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))

    override func tearDown() {
        window.isHidden = true
        super.tearDown()
    }

    func testShadersAndSpritesRunInAWindowWithoutASceneLikeTheFrameClock() {
        window.isHidden = false
        window.windowScene = nil
        XCTAssertNil(window.windowScene)
        XCTAssertTrue(LoomFrameClock.shows(window))
        XCTAssertTrue(LoomShaderTicker.isOnScreen(window))
        let sprites = LoomSpriteView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.addSubview(sprites)
        XCTAssertFalse(sprites.isPaused)
    }

    func testHidingTheWindowPausesSpritesUntilItIsShown() {
        window.isHidden = false
        let sprites = LoomSpriteView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.addSubview(sprites)
        window.isHidden = true
        XCTAssertFalse(LoomFrameClock.shows(window))
        XCTAssertFalse(LoomShaderTicker.isOnScreen(window))
        waitUntil { sprites.isPaused }
        window.isHidden = false
        waitUntil { !sprites.isPaused }
    }
}
#endif
