import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomTools

final class LibraryBrowserSourceRefreshTests: XCTestCase {
    func testSearchEditsKeepSelectionAndReplaceEqualSizedResults() throws {
        let frame = CGRect(x: 0, y: 0, width: 420, height: 600)
        let window = makeWindow(frame: frame)
        let browser = LibraryBrowserView(frame: frame)
        window.contentView = browser
        defer { window.close() }
        browser.update(source: "state probeLeft = 1\nstate probeRight = 2\nText(probeLeft)", data: LoomCompletionData())
        func type(_ query: String) { browser.receive("query", [.string(query)]) }
        type("probe")
        XCTAssertTrue(browser.selectEntry(named: "probeRight"))
        type("PROBE ")
        XCTAssertEqual(browser.selectedEntry?.name, "probeRight")
        type("probeL")
        XCTAssertEqual(browser.visibleEntryNames, ["probeLeft"])
        type("probeR")
        XCTAssertEqual(browser.visibleEntryNames, ["probeRight"])
        var inserted: String?
        browser.onInsert = { entry, _ in inserted = entry.name }
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "probeRight")
    }

    func testDeferredSourceReplacesTheCatalogOnceAndKeepsTheSelectedEntry() throws {
        let frame = CGRect(x: 0, y: 0, width: 420, height: 600)
        let window = makeWindow(frame: frame, deferred: true)
        defer { window.close() }
        let browser = LibraryBrowserView(frame: frame)
        window.contentView = browser
        let data = LoomCompletionData()
        browser.update(source: "state pinned = 1\nText(pinned)", data: data)
        XCTAssertTrue(browser.selectEntry(named: "pinned"))
        let initialCount = browser.visibleEntryNames.count

        browser.update(source: "state pinned = 1\nstate temporary = 2\nText(pinned)", data: data, deferred: true)
        browser.update(source: "state pinned = 1\nstate latest = 2\nText(pinned)", data: data, deferred: true)
        let names = browser.visibleEntryNames
        XCTAssertTrue(names.contains("latest"))
        XCTAssertFalse(names.contains("temporary"))
        XCTAssertEqual(names.count, initialCount + 1)
        XCTAssertEqual(browser.selectedEntry?.qualifiedName, "pinned")
    }

    func testInsertDoesNotUseAnEntryRemovedByAPendingSourceUpdate() {
        let browser = LibraryBrowserView()
        let data = LoomCompletionData()
        browser.update(source: "state previous = 1\nText(previous)", data: data)
        XCTAssertTrue(browser.selectEntry(named: "previous"))
        var inserted: String?
        browser.onInsert = { entry, _ in inserted = entry.qualifiedName }

        browser.update(source: "state latest = 1\nText(latest)", data: data, deferred: true)
        XCTAssertFalse(browser.insertSelected())
        XCTAssertNil(inserted)
        browser.receive("query", [.string("latest")])
        XCTAssertEqual(browser.visibleEntryNames, ["latest"])
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "latest")
    }
}
