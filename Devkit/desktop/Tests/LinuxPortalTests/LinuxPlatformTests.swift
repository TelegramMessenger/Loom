import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class LinuxPlatformTests: XCTestCase {
    func testServicesWithoutALinuxVersionComeFromTheInstalledPlatform() {
        let base = Platform.current
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle())
        XCTAssertTrue(platform.mediaControls === base.mediaControls)
        XCTAssertTrue(platform.application === base.application)
        XCTAssertTrue(platform.capturePermissions === base.capturePermissions)
        XCTAssertTrue(platform.location === base.location)
        XCTAssertTrue(platform.userVerification === base.userVerification)
        XCTAssertTrue(platform.mapSnapshots === base.mapSnapshots)
        XCTAssertTrue(platform.formulaFonts === base.formulaFonts)
        XCTAssertEqual(platform.biometricsAvailable, base.biometricsAvailable)
        XCTAssertEqual(platform.distanceString(meters: 1_500), base.distanceString(meters: 1_500))
        let helper = IsolatedHelper(name: "helper", operations: [.echo])
        XCTAssertTrue(platform.isolatedService(helper) === base.isolatedService(helper))
    }

    func testTheApplicationMakesATrayItemOnTheBus() throws {
        let base = Platform.current.application, tray = Tray()
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: tray).application
        let item = try XCTUnwrap(application.makeStatusItem())
        item.setTooltip("2 unread")
        XCTAssertEqual(tray.shown?.title, "Telegram")
        XCTAssertEqual(tray.shown?.tooltip, "2 unread")
        item.remove()
        XCTAssertNil(tray.shown)
        application.dockBadgeLabel = "2"
        defer { base.dockBadgeLabel = nil }
        XCTAssertEqual(base.dockBadgeLabel, "2")
    }

    func testIdleTimeComesFromTheReadings() {
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(mutter: 90_000))
        XCTAssertEqual(platform.input.idleTime, 90)
        XCTAssertEqual(platform.input.interactionIdleTime, 90)
    }

    func testEitherVariableMarksAWaylandSession() {
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "wayland"]))
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "", "DISPLAY": ":0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession([:]))
    }

    private final class Tray: StatusNotifierBus {
        var shown: StatusNotifierItemDescriptor?

        func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void) {
            shown = item
            reply(true)
        }
        func update(_ item: StatusNotifierItemDescriptor) { shown = item }
        func remove() { shown = nil }
        func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private func idle(mutter: UInt64? = nil) -> LinuxIdleTime {
        LinuxIdleTime(isWaylandSession: false, mutter: { mutter }, screenSaver: { nil })
    }
}
