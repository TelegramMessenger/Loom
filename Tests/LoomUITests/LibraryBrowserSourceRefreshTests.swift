import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomTools

final class LibraryBrowserSourceRefreshTests: LoomUITestCase {
    private func open(_ source: String) -> LibraryBrowserView {
        let browser = LibraryBrowserView(frame: CGRect(x: 0, y: 0, width: 420, height: 600))
        keepWindow(browser)
        browser.update(source: source, data: LoomCompletionData())
        return browser
    }

    private func listed(_ browser: LibraryBrowserView) -> [String] {
        (browser.host.loomView.runtime.value(of: "rows")?.asList ?? []).compactMap { row in
            guard case let .record(entry) = row else { return nil }
            return entry["name"]?.asString
        }
    }

    func testSearchEditsKeepSelectionAndReplaceEqualSizedResults() throws {
        let browser = open("state probeLeft = 1\nstate probeRight = 2\nText(probeLeft)")
        func type(_ query: String) { browser.receive("query", [.string(query)]) }
        type("probe")
        XCTAssertTrue(browser.selectEntry(named: "probeRight"))
        browser.host.set("rows", .list([]))
        type("PROBE ")
        XCTAssertEqual(listed(browser), [], "the same result doesn't send the list again")
        XCTAssertEqual(browser.selectedEntry?.name, "probeRight")
        for name in ["probeLeft", "probeRight"] {
            type(String(name.prefix(6)))
            XCTAssertEqual(browser.visibleEntryNames, [name])
            XCTAssertEqual(listed(browser), [name])
        }
        var inserted: String?
        browser.onInsert = { entry, _ in inserted = entry.name }
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "probeRight")
    }

    func testTheArrowKeysMoveTheSelection() throws {
        let browser = open("state probeLeft = 1\nstate probeRight = 2")
        for (key, name) in [(125, "probeRight"), (126, "probeLeft")] as [(UInt16, String)] {
            browser.host.loomView.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)))
            XCTAssertEqual(browser.selectedEntry?.name, name)
        }
    }

    func testDeferredSourceReplacesTheCatalogOnceAndKeepsTheSelectedEntry() throws {
        let browser = open("state pinned = 1\nText(pinned)"), initial = listed(browser)
        XCTAssertTrue(browser.selectEntry(named: "pinned"))
        for name in ["temporary", "latest"] {
            browser.update(source: "state pinned = 1\nstate \(name) = 2\nText(pinned)", data: LoomCompletionData(), deferred: true)
        }
        XCTAssertEqual(listed(browser), initial, "a delayed source leaves the list alone")
        awaitMain(after: 0.2)
        let names = listed(browser)
        XCTAssertTrue(names.contains("latest"))
        XCTAssertFalse(names.contains("temporary"))
        XCTAssertEqual(names.count, initial.count + 1)
        XCTAssertEqual(browser.selectedEntry?.qualifiedName, "pinned")
    }

    func testInsertDoesNotUseAnEntryRemovedByAPendingSourceUpdate() {
        let browser = open("state previous = 1\nText(previous)")
        XCTAssertTrue(browser.selectEntry(named: "previous"))
        var inserted: String?
        browser.onInsert = { entry, _ in inserted = entry.qualifiedName }

        browser.update(source: "state latest = 1\nText(latest)", data: LoomCompletionData(), deferred: true)
        XCTAssertFalse(browser.insertSelected())
        XCTAssertNil(inserted)
        browser.receive("query", [.string("latest")])
        XCTAssertEqual(browser.visibleEntryNames, ["latest"])
        XCTAssertTrue(browser.insertSelected())
        XCTAssertEqual(inserted, "latest")
    }
}
