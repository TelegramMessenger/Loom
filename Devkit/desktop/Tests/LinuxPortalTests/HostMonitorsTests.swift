import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class HostMonitorsTests: XCTestCase {
    private final class Source: LinuxDisplaySource {
        func currentMonitors() -> [LinuxMonitor] {
            [LinuxMonitor(name: "left", geometry: LinuxRect(x: 0, y: 0, width: 1280, height: 800)),
             LinuxMonitor(name: "right", geometry: LinuxRect(x: 1280, y: 0, width: 1600, height: 900), isPrimary: true)]
        }

        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    func testMonitorsOfTheRunningSession() throws {
        guard let expected = ProcessInfo.processInfo.environment["LOOM_MONITORS_SMOKE"] else { throw XCTSkip("LOOM_MONITORS_SMOKE is not set") }
        let monitors = try XCTUnwrap(HostMonitors.connect()).currentMonitors()
        let found = monitors.map { "\($0.name) \(Int($0.geometry.x)),\(Int($0.geometry.y)) \(Int($0.geometry.width))x\(Int($0.geometry.height)) @\($0.scale) \($0.framesPerSecond)" }
        XCTAssertEqual(found.sorted().joined(separator: " | "), expected)
    }

    func testTheMainScreenShowsTheFrontWindow() {
        var front = LoomArea()
        let screens = Source().makeScreens { front }
        XCTAssertEqual(screens.main?.frame.size, CGSize(width: 1600, height: 900))
        front = LoomArea(x: 0, y: 0, width: 1280, height: 800)
        XCTAssertEqual(screens.main?.frame.size, CGSize(width: 1280, height: 800))
        XCTAssertEqual(screens.primary?.frame.size, CGSize(width: 1600, height: 900))
        front = LoomArea(x: 1280, y: 0, width: 1600, height: 900)
        XCTAssertEqual(screens.main, screens.primary)
    }
}
