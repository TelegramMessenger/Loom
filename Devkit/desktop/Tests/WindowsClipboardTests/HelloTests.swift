#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class HelloTests: XCTestCase {
    func testThePlatformInstallsWindowsUserVerification() {
        let platform = WindowsPlatform(FakeOwner())
        XCTAssertTrue(platform.userVerification is WindowsUserVerification)
        XCTAssertEqual(platform.biometricsAvailable, platform.userVerification.biometry.isAvailable)
    }

    func testReadStateReportsValidAvailabilityAndFactors() {
        let host = HostHello()
        let done = expectation(description: "hello state")
        host.readState { state in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNotNil(WindowsHelloAvailability(rawValue: state.availability))
            XCTAssertTrue(state.present.isSubset(of: .all))
            XCTAssertTrue(state.enrolled.isSubset(of: state.present))
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testForeignWindowVerificationRefusesPromptAndDeliversOnMain() {
        let desktop = UInt64(UInt(bitPattern: GetDesktopWindow()))
        let host = HostHello(window: { desktop })
        let done = expectation(description: "refused")
        var observation: PlatformObservation?
        observation = host.requestVerification(message: "Verify identity") { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(result, WindowsHelloResult.canceled.rawValue)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        observation?.cancel()
    }

    func testOwnedBackgroundWindowRefusesPrompt() throws {
        let window = try XCTUnwrap(CreateWindowExW(
            0,
            Array("STATIC".utf16) + [0],
            Array("Loom hello".utf16) + [0],
            DWORD(WS_OVERLAPPEDWINDOW),
            100, 100, 320, 240,
            nil, nil, nil, nil
        ))
        defer { DestroyWindow(window) }
        let handle = UInt64(UInt(bitPattern: window))
        let host = HostHello(window: { handle })
        let done = expectation(description: "background refused")
        var observation: PlatformObservation?
        observation = host.requestVerification(message: "Verify identity") { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(result, WindowsHelloResult.canceled.rawValue)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        observation?.cancel()
    }

    func testCancellingVerificationDeliversNothing() {
        let desktop = UInt64(UInt(bitPattern: GetDesktopWindow()))
        let host = HostHello(window: { desktop })
        for _ in 0..<25 {
            var isCancelled = false
            let observation = host.requestVerification(message: "Cancelled") { _ in
                XCTAssertFalse(isCancelled)
            }
            observation.cancel()
            isCancelled = true
            observation.cancel()
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    }

    func testPlatformVerificationCompletesWithoutForegroundWindow() {
        let platform = WindowsPlatform(FakeOwner())
        let done = expectation(description: "verify")
        let observation = platform.userVerification.verify(.deviceOwner, reason: "Unlock") { result in
            XCTAssertTrue(Thread.isMainThread)
            switch result {
            case .success:
                XCTFail("expected unavailable or cancelled without a foreground app window")
            case .failure(let error):
                XCTAssertTrue(error == .cancelled || error == .unavailable, "\(error)")
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        observation.cancel()
    }
}
#endif
