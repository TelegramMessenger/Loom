import Foundation
import PlatformServices
import XCTest
@testable import LinuxPortal

final class PowerTests: XCTestCase {
    func testPowerOnAPrivateBus() throws {
        guard ProcessInfo.processInfo.environment["LOOM_POWER_SMOKE"] != nil else { throw XCTSkip("LOOM_POWER_SMOKE is not set") }
        let power = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: LinuxPlatform.systemIdleTime()).power
        let wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        var events: [Int?] = []
        var received = expectation(description: "initial battery")
        HostMainQueue.wake = { DispatchQueue.main.async { received.fulfill() } }
        let observation = power.observeBattery(on: .main) { battery in
            XCTAssertTrue(Thread.isMainThread)
            events.append(battery.percent)
        }
        defer { observation.cancel() }
        wait(for: [received], timeout: 5)
        XCTAssertEqual(events, [42])

        func check(_ name: String, _ expected: [Int?]) throws {
            received = expectation(description: name)
            try step(name)
            wait(for: [received], timeout: 5)
            XCTAssertEqual(events, expected)
        }
        try check("change", [42, 15])
        try check("remove", [42, 15, nil])
        try step("hold")
        try step("stop")
        try check("restart", [42, 15, nil, 60])
        try step("late")
        try check("change", [42, 15, nil, 60, 15])

        observation.cancel()
        try step("silent")
        HostMainQueue.wake = {}
        let queue = DispatchQueue(label: "power test")
        let fresh = expectation(description: "new subscription reads the current level")
        let next = power.observeBattery(on: queue) { battery in
            dispatchPrecondition(condition: .onQueue(queue))
            XCTAssertEqual(battery.percent, 30)
            fresh.fulfill()
        }
        defer { next.cancel() }
        wait(for: [fresh], timeout: 5)
        XCTAssertEqual(events, [42, 15, nil, 60, 15])
    }

    private func step(_ name: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gdbus")
        process.arguments = ["call", "--system", "--dest", "test.Power", "--object-path", "/test", "--method", "test.Power.Step", name]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, name)
    }
}
