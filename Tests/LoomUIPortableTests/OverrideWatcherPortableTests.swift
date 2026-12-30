import Foundation
@testable import LoomUI
import XCTest

final class OverrideWatcherPortableTests: XCTestCase {
    func testAResultFromBeforeAReloadIsNotApplied() {
        let watcher = LoomOverrideWatcher(directory: FileManager.default.temporaryDirectory.appendingPathComponent("watcher-\(UUID().uuidString)"))
        let started = expectation(description: "the slow reading has started"), reloaded = DispatchSemaphore(value: 0), read = expectation(description: "read")
        var prepared = 0, applied: [Int] = []
        let subscription = watcher.observe(id: "home", prepare: { () -> Int in
            prepared += 1
            let number = prepared
            if number == 1 { started.fulfill(); reloaded.wait() }
            return number
        }, apply: { applied.append($0) })
        watcher.notify(["home"])
        wait(for: [started], timeout: 10)
        watcher.reloadAll()
        XCTAssertEqual(applied, [2])
        reloaded.signal()
        watcher.notify(["other"])
        DispatchQueue.global().async { watcher.flush(); DispatchQueue.main.async { read.fulfill() } }
        wait(for: [read], timeout: 10)
        XCTAssertEqual(applied, [2], "the result that was read before the reload comes too late")
        watcher.notify(["home"])
        let next = expectation(description: "read again")
        DispatchQueue.global().async { watcher.flush(); DispatchQueue.main.async { next.fulfill() } }
        wait(for: [next], timeout: 10)
        XCTAssertEqual(applied, [2, 3])
        withExtendedLifetime(subscription) {}
    }
}
