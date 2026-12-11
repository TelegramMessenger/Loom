import AppKit
import LoomCompiler
import XCTest
@testable import LoomTools

final class LibraryBrowserSourceRefreshTests: XCTestCase {
    func testDeferredSourceReplacesTheCatalogOnceAndKeepsTheSelectedEntry() throws {
        let frame = CGRect(x: 0, y: 0, width: 420, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let browser = LibraryBrowserView(frame: frame)
        window.contentView = browser
        let data = LoomCompletionData()
        func table(in view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        let rows = try XCTUnwrap(table(in: browser))
        browser.update(source: "state pinned = 1\nText(pinned)", data: data)
        XCTAssertTrue(browser.selectEntry(named: "pinned"))
        let initialCount = rows.numberOfRows

        browser.update(source: "state pinned = 1\nstate temporary = 2\nText(pinned)", data: data, deferred: true)
        browser.update(source: "state pinned = 1\nstate latest = 2\nText(pinned)", data: data, deferred: true)
        XCTAssertEqual(rows.numberOfRows, initialCount)
        let names = browser.visibleEntryNames
        XCTAssertTrue(names.contains("latest"))
        XCTAssertFalse(names.contains("temporary"))
        XCTAssertEqual(rows.numberOfRows, initialCount + 1)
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
        browser.setQuery("latest")
        XCTAssertEqual(browser.visibleEntryNames, ["latest"])
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "latest")
    }
}
