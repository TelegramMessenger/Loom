import Foundation
import LinuxPortal
import PlatformLinux
import PlatformServices
import XCTest

func runDriver(_ driver: String, _ step: String) throws -> String {
    let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: output)
    defer { try? FileManager.default.removeItem(at: output) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: driver)
    process.arguments = [step]
    process.standardOutput = try FileHandle(forWritingTo: output)
    try process.run()
    process.waitUntilExit()
    return try String(contentsOf: output, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
}

final class FprintSmokeTests: XCTestCase {
    func testFingerprintChecksOnASystemBus() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_FPRINT_SMOKE"] else { throw XCTSkip("LOOM_FPRINT_SMOKE is not set") }
        XCTAssertTrue(LinuxPlatform.install())
        XCTAssertTrue(LinuxPlatform.install())
        let verification = try XCTUnwrap(Platform.current.userVerification as? FprintUserVerification)
        var results: [String] = []

        func verify(_ name: String, finished: XCTestExpectation? = nil) -> PlatformObservation {
            verification.verify(.biometrics, reason: "unlock") { result in
                switch result {
                case .success: results.append(name + " verified")
                case let .failure(error): results.append(name + " \(error)")
                }
                finished?.fulfill()
            }
        }
        func check(_ step: String, _ scans: [String], _ expected: String..., reader: String = "free") throws {
            results = []
            let finished = expectation(description: step)
            let request = verify(step, finished: finished)
            for scan in scans { _ = try runDriver(driver, scan) }
            wait(for: [finished], timeout: 40)
            request.cancel()
            let left = try runDriver(driver, "reader")
            print("fingerprint smoke: \(results.joined(separator: ", ")), reader \(left)")
            XCTAssertTrue(expected.contains { results == [step + " " + $0] }, "\(results)")
            XCTAssertEqual(left, reader, step)
        }
        func waitForBiometry(_ expected: PlatformBiometry) {
            let deadline = Date().addingTimeInterval(20)
            while verification.biometry != expected, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            XCTAssertEqual(verification.biometry, expected)
        }

        waitForBiometry(PlatformBiometry(kind: .fingerprint, isAvailable: true))
        try check("match", ["match"], "verified")
        try check("short touch and match", ["retry", "match"], "verified")
        try check("wrong finger and match", ["wrong", "match"], "verified")
        try check("three wrong fingers", ["wrong", "wrong", "wrong"], "failed")
        try check("restart", ["restart"], "unavailable")
        try check("match after the restart", ["match"], "verified")
        try check("broken reader", ["error"], "unavailable")
        try check("match after the error", ["match"], "verified")
        try check("unplugged reader", ["unplug"], "failed", "unavailable", reader: "gone")
        waitForBiometry(.none)
        _ = try runDriver(driver, "restart")
        waitForBiometry(PlatformBiometry(kind: .fingerprint, isAvailable: true))

        results = []
        let finished = expectation(description: "two checks")
        finished.expectedFulfillmentCount = 2
        let two = [verify("first", finished: finished), verify("second", finished: finished)]
        _ = try runDriver(driver, "match")
        _ = try runDriver(driver, "wrong")
        _ = try runDriver(driver, "match")
        wait(for: [finished], timeout: 40)
        XCTAssertEqual(results, ["first verified", "second verified"])
        two.forEach { $0.cancel() }

        results = []
        for milliseconds in 0 ..< 60 {
            let request = verify("cancelled")
            RunLoop.main.run(until: Date().addingTimeInterval(Double(milliseconds) / 1_000))
            request.cancel()
        }
        XCTAssertEqual(try runDriver(driver, "reader"), "free")
        XCTAssertEqual(results, [])
        try check("match after 60 cancelled checks", ["match"], "verified")
    }
}
