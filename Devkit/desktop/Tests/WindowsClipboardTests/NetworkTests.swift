#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class NetworkTests: XCTestCase {
    func testThePlatformReportsTheConnectionInUse() throws {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.network is WindowsNetwork)
        let state = try XCTUnwrap(HostNetwork().currentNetworkState())
        let reported = expectation(description: "path")
        let observation = Platform.current.network.observePath(on: .global()) {
            XCTAssertEqual($0.isConnected, !state.connectivity.isEmpty)
            XCTAssertEqual($0.isMetered, !state.cost.isDisjoint(with: [.fixed, .variable, .overDataLimit, .roaming]))
            reported.fulfill()
        }
        wait(for: [reported], timeout: 10)
        observation.cancel()
    }

    func testAChangeReachesEveryObserverUntilItIsCancelled() {
        var calls: [String] = []
        let first = HostNetwork().observeNetworkChanges { calls.append("first") }
        let second = HostNetwork().observeNetworkChanges { calls.append("second") }
        HostNetwork.changed()
        XCTAssertEqual(calls.sorted(), ["first", "second"])
        first.cancel()
        HostNetwork.changed()
        XCTAssertEqual(calls.sorted(), ["first", "second", "second"])
        second.cancel()
        HostNetwork.changed()
        XCTAssertEqual(calls.count, 3)
    }
}
#endif
