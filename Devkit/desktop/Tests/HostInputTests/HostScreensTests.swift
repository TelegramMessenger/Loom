#if LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import XCTest

final class HostScreensTests: XCTestCase {
    func testTheMainScreenShowsTheFrontWindow() {
        let left = screen(1, x: 0), right = screen(2, x: 1920)
        var connected = [left, right], front: PlatformScreen?, changed: () -> Void = {}, seen: [[UInt32?]] = []
        let window = PlatformWindowInfo(processIdentifier: 7, layer: 0, ownerName: "Notes", title: "Letter", frame: left.frame)
        let store = PlatformScreensStore(initial: [], readLayout: { connected }, readScreens: { $0 }, readWindow: { number, _ in number == 3 ? window : nil }) {
            changed = $0
            return PlatformBlockObservation {}
        }
        let screens = HostScreens(store) { front }
        XCTAssertEqual(screens.main, left)
        front = right
        XCTAssertEqual(screens.main, right)
        XCTAssertEqual(screens.primary, left)
        XCTAssertEqual(screens.all, [left, right])
        XCTAssertEqual(screens.inspectWindow(number: 3), window)
        XCTAssertNil(screens.inspectWindow(number: 4))
        let observation = screens.observeParameters { seen.append(screens.all.map(\.displayID)) }
        changed()
        connected = [left]
        front = nil
        changed()
        XCTAssertEqual(screens.main, left)
        observation.cancel()
        connected = []
        changed()
        XCTAssertNil(screens.main)
        XCTAssertEqual(seen, [[1]])
    }

    func testCaptureNeedsNoAccessWhereTheSystemNeverAsks() {
        let store = PlatformScreensStore(initial: [], readLayout: { [PlatformScreen]() }, readScreens: { $0 }) { _ in
            PlatformBlockObservation {}
        }
        let asking = HostScreens(store) { nil }, neverAsking = HostScreens(store, capturesWithoutAsking: true) { nil }
        XCTAssertEqual(asking.captureAvailable, store.captureAvailable)
        XCTAssertEqual(asking.requestCaptureAccess(), store.requestCaptureAccess())
        XCTAssertTrue(neverAsking.captureAvailable && neverAsking.requestCaptureAccess())
    }

    private func screen(_ id: UInt32, x: CGFloat) -> PlatformScreen {
        let frame = CGRect(x: x, y: 0, width: 1920, height: 1080)
        return PlatformScreen(displayID: id, frame: frame, visibleFrame: frame, backingScaleFactor: 1)
    }
}
#endif
