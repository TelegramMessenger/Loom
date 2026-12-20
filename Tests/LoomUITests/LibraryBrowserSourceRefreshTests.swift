import AppKit
import LoomCompiler
import XCTest
@testable import LoomTools

final class LibraryBrowserSourceRefreshTests: XCTestCase {
    private func table(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private final class CountingDataSource: NSObject, NSTableViewDataSource {
        let browser: LibraryBrowserView
        var queries = 0

        init(_ browser: LibraryBrowserView) { self.browser = browser }

        func numberOfRows(in tableView: NSTableView) -> Int {
            queries += 1
            return browser.numberOfRows(in: tableView)
        }
    }

    func testSearchEditsKeepSelectionAndReplaceEqualSizedResults() throws {
        let frame = CGRect(x: 0, y: 0, width: 420, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let browser = LibraryBrowserView(frame: frame)
        window.contentView = browser
        defer { window.close() }
        browser.update(source: "state probeLeft = 1\nstate probeRight = 2\nText(probeLeft)", data: LoomCompletionData())
        let search = try XCTUnwrap(browser.subviews.compactMap { $0 as? NSSearchField }.first)
        XCTAssertTrue(window.makeFirstResponder(search))
        let field = try XCTUnwrap(search.currentEditor() as? NSTextView)
        let counter = CountingDataSource(browser)
        let rows = try XCTUnwrap(table(in: browser))
        rows.dataSource = counter
        func type(_ query: String) {
            field.insertText(query, replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        }
        type("probe")
        XCTAssertTrue(browser.selectEntry(named: "probeRight"))
        let matches = counter.queries
        type("PROBE ")
        XCTAssertEqual(counter.queries, matches)
        XCTAssertEqual(browser.selectedEntry?.name, "probeRight")
        type("probeL")
        XCTAssertEqual(browser.visibleEntryNames, ["probeLeft"])
        let left = counter.queries
        type("probeR")
        XCTAssertEqual(browser.visibleEntryNames, ["probeRight"])
        var inserted: String?
        browser.onInsert = { entry, _ in inserted = entry.name }
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "probeRight")
        XCTAssertGreaterThan(counter.queries, left)
    }

    func testDeferredSourceReplacesTheCatalogOnceAndKeepsTheSelectedEntry() throws {
        let frame = CGRect(x: 0, y: 0, width: 420, height: 600)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let browser = LibraryBrowserView(frame: frame)
        window.contentView = browser
        let data = LoomCompletionData()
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
