import AppKit
import LoomTools
import LoomUI
import XCTest

final class EditorSidebarFilterTests: XCTestCase {
    func testTypingFurtherIntoTheSameMatchesKeepsTheSidebarRows() throws {
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
        let browser = try makeBrowser()
        let field = try XCTUnwrap(views(LoomSearchView.self, in: browser).first)
        let table = try XCTUnwrap(views(NSTableView.self, in: browser).first)
        let counter = CountingDataSource(browser)
        table.dataSource = counter

        field.setString("AL")
        XCTAssertGreaterThan(counter.queries, 0)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(browser.selectedIndex, 0)
        let matchingRows = counter.queries

        field.setString("Alp")
        field.setString("ALP")
        XCTAssertEqual(counter.queries, matchingRows)
        XCTAssertEqual(browser.filterQuery, "ALP")
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(browser.selectedIndex, 0)

        field.setString("beta")
        XCTAssertGreaterThan(counter.queries, matchingRows)
        XCTAssertEqual(table.numberOfRows, 2)
        let cell = try XCTUnwrap(browser.tableView(table, viewFor: table.tableColumns[0], row: 1))
        XCTAssertTrue(views(NSTextField.self, in: cell).contains { $0.stringValue == "Beta" })
    }

    func testEnteringAndClearingASectionQueryUpdatesTheCountWithoutReplacingIdenticalRows() throws {
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
        let browser = try makeBrowser()
        let field = try XCTUnwrap(views(LoomSearchView.self, in: browser).first)
        let table = try XCTUnwrap(views(NSTableView.self, in: browser).first)
        let counter = CountingDataSource(browser)
        table.dataSource = counter
        XCTAssertEqual(table.numberOfRows, 4)
        let initialQueries = counter.queries

        field.setString("toolkit")
        XCTAssertEqual(table.numberOfRows, 4)
        XCTAssertEqual(browser.filterQuery, "toolkit")
        XCTAssertTrue(views(NSTextField.self, in: browser).contains { $0.stringValue == "3/3" })

        field.setString("")
        XCTAssertEqual(table.numberOfRows, 4)
        XCTAssertEqual(browser.filterQuery, "")
        XCTAssertFalse(views(NSTextField.self, in: browser).contains { $0.stringValue == "3/3" })
        XCTAssertEqual(counter.queries, initialQueries)
    }

    private func makeBrowser() throws -> LoomEditorBrowserView {
        let suite = "loom-sidebar-filter-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let items = ["Alpha", "Beta", "Gamma"].map { title in
            LoomEditorBrowserItem(title: title, section: "Toolkit") {
                LoomEditorConfiguration(title: title, source: #"Text("Gallery")"#,
                                        context: LoomUIContext(theme: .light, localize: { $0 }))
            }
        }
        let browser = LoomEditorBrowserView(items: items, layoutStore: LoomEditorLayoutStore(defaults: defaults))
        addTeardownBlock {
            browser.releaseAllEditors()
            defaults.removePersistentDomain(forName: suite)
        }
        browser.layoutSubtreeIfNeeded()
        return browser
    }

    private func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        let match = (root as? T).map { [$0] } ?? []
        return match + root.subviews.flatMap { views(type, in: $0) }
    }

    private final class CountingDataSource: NSObject, NSTableViewDataSource {
        let browser: LoomEditorBrowserView
        var queries = 0

        init(_ browser: LoomEditorBrowserView) { self.browser = browser }

        func numberOfRows(in tableView: NSTableView) -> Int {
            queries += 1
            return browser.numberOfRows(in: tableView)
        }
    }
}
