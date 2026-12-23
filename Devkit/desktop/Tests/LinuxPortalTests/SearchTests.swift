import Foundation
import LinuxPortal
import PlatformLinux
import PlatformServices
import XCTest

final class SearchTests: XCTestCase {
    func testSearchOnPrivateBus() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_SEARCH_SMOKE"] else { throw XCTSkip("LOOM_SEARCH_SMOKE is not set") }
        let base = Platform.current
        defer { Platform.install(base) }
        LinuxPlatform.install()
        let application = Platform.current.application, media = Platform.current.mediaControls
        let fallback = Platform.current.searchIndex
        XCTAssertFalse(fallback is GnomeSearchProvider)
        LinuxPlatform.install(searchProvider: (busName: "org.example.Occupied", objectPath: "/org/example/Search"))
        weak var replaced = Platform.current.searchIndex
        let endpoint = (busName: "org.example.Search", objectPath: "/org/example/Search")
        LinuxPlatform.install(searchProvider: endpoint)
        XCTAssertNil(replaced)
        weak var published = Platform.current.searchIndex
        try exercise(driver, index: Platform.current.searchIndex)
        published?.onRequest = { [observation = PlatformBlockObservation(Self.checkIndexAccess)] _ in observation.cancel() }
        LinuxPlatform.install()
        XCTAssertNil(published)
        XCTAssertTrue(Platform.current.searchIndex === fallback)
        try drive(driver, "disabled")

        LinuxPlatform.install(searchProvider: endpoint)
        try drive(driver, "empty")
        LinuxPlatform.install()
        try drive(driver, "disabled")
        XCTAssertTrue(Platform.current.application === application)
        XCTAssertTrue(Platform.current.mediaControls === media)
    }

    private static func checkIndexAccess() {
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = Platform.current.searchIndex
            read.signal()
        }
        XCTAssertEqual(read.wait(timeout: .now() + 2), .success)
    }

    private func exercise(_ driver: String, index: PlatformSearchIndex) throws {
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255]))))
        let publisher = PlatformSearchPublisher(index: index)
        publisher.hide([])
        publisher.show([
            PlatformSearchEntry(id: "1", title: "Alice", detail: "Friend", thumbnail: image, kind: "Contact"),
            PlatformSearchEntry(id: "2", title: "Bob", detail: String(repeating: "b", count: 5000), kind: "Contact"),
            PlatformSearchEntry(id: "1\0hidden", title: "Alice", detail: "", kind: "Contact"),
            PlatformSearchEntry(id: String(repeating: "x", count: 1025), title: "Alice", detail: "", kind: "Contact"),
        ])
        var requests: [PlatformSearchRequest] = []
        index.onRequest = { request in
            XCTAssertTrue(Thread.isMainThread)
            requests.append(request)
            publisher.hide(["1"])
        }
        defer { index.onRequest = nil }

        try drive(driver, "search")
        XCTAssertEqual(requests, [.open(id: "1", terms: ["ali", "fr"]), .search(terms: ["alice"]), .search(terms: ["work", "group"])])
    }

    private func drive(_ driver: String, _ step: String) throws {
        let finished = expectation(description: step)
        let process = Process()
        process.terminationHandler = { _ in finished.fulfill() }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-B", driver, step]
        try process.run()
        wait(for: [finished], timeout: 15)
        guard !process.isRunning else { return process.terminate() }
        XCTAssertEqual(process.terminationStatus, 0)
    }
}
