import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class LibraryBrowserPortableTests: XCTestCase {
    func testSearchReusesNormalizedRowsAndRetainsSelection() throws {
        var browser = LibraryBrowserState()
        browser.source = "state probeLeft = 1\nstate probeRight = 2\nText(probeLeft)"
        browser.query = "probe"
        XCTAssertTrue(browser.reload(searchChanged: false, sourcePending: false, previousEntry: nil))
        XCTAssertEqual(browser.visibleEntryNames, ["probeLeft", "probeRight"])
        let pinned = try XCTUnwrap(browser.selection(at: XCTUnwrap(browser.findRow(named: "probeRight")))?.entry)
        browser.query = "PROBE "
        XCTAssertFalse(browser.reload(searchChanged: true, sourcePending: false, previousEntry: pinned))
        XCTAssertEqual(browser.selected?.entry, pinned)
        browser.query = "probeL"
        XCTAssertTrue(browser.reload(searchChanged: true, sourcePending: false, previousEntry: pinned))
        XCTAssertEqual(browser.visibleEntryNames, ["probeLeft"])
        let leftEntry = try XCTUnwrap(browser.selected?.entry)
        browser.query = "probeR"
        XCTAssertTrue(browser.reload(searchChanged: true, sourcePending: false, previousEntry: leftEntry))
        XCTAssertEqual(browser.visibleEntryNames, ["probeRight"])
        XCTAssertNil(browser.insertion(requested: leftEntry, selectedRow: browser.selectedRow))
        XCTAssertEqual(browser.insertion(requested: pinned, selectedRow: browser.selectedRow)?.entry.qualifiedName, "probeRight")
    }

    func testInsertedModifiersHaveOneDot() throws {
        var browser = LibraryBrowserState()
        browser.filter = .modifiers
        browser.reload(searchChanged: false, sourcePending: false, previousEntry: nil)
        let entries = browser.rows.indices.compactMap { browser.selection(at: $0)?.entry }
        XCTAssertFalse(entries.isEmpty)
        for entry in entries {
            for source in ["Text(\"🍓\")", "Text(\"🍓\")."] {
                let snippet = LibraryBrowserState.snippet(for: entry, in: source, at: source.utf16.count)
                XCTAssertTrue((source + snippet).hasPrefix("Text(\"🍓\").\(entry.name)"), snippet)
            }
        }
        let text = try XCTUnwrap(LoomDocCatalog.viewEntries.first { $0.name == "Text" })
        XCTAssertEqual(LibraryBrowserState.snippet(for: text, in: "", at: 0), text.insertTemplate)
    }

    func testPendingSourceRefreshRetainsValidEntryAndRejectsStaleInsertion() throws {
        var browser = LibraryBrowserState()
        browser.source = "state pinned = 1\nstate previous = 2\nText(pinned)"
        browser.query = ""
        browser.reload(searchChanged: false, sourcePending: false, previousEntry: nil)
        let pinned = try XCTUnwrap(browser.selection(at: XCTUnwrap(browser.findRow(named: "pinned")))?.entry)
        let previous = try XCTUnwrap(browser.selection(at: XCTUnwrap(browser.findRow(named: "previous")))?.entry)
        browser.source = "state pinned = 1\nstate temporary = 2\nText(pinned)"
        browser.source = "state pinned = 1\nstate latest = 2\nText(pinned)"
        XCTAssertTrue(browser.visibleEntryNames.contains("previous"))
        XCTAssertTrue(browser.reload(searchChanged: true, sourcePending: true, previousEntry: pinned))
        XCTAssertTrue(browser.visibleEntryNames.contains("latest"))
        XCTAssertFalse(browser.visibleEntryNames.contains("temporary"))
        XCTAssertFalse(browser.visibleEntryNames.contains("previous"))
        XCTAssertEqual(browser.selected?.entry.qualifiedName, "pinned")
        let latest = try XCTUnwrap(browser.findRow(named: "latest"))
        XCTAssertNil(browser.insertion(requested: previous, selectedRow: latest))
        XCTAssertNil(browser.selection(at: -1))
        XCTAssertNil(browser.selection(at: browser.rows.count))
    }

    func testImportedAndUnimportedLibraryRowsPreserveIdentityAndImportDecision() throws {
        let library = LoomLibrary(name: "sample", summary: "Sample library", functions: [
            LoomFunction("group.publicCall", ["label"], returnType: "string", summary: "Public entry")
        ])
        var browser = LibraryBrowserState()
        browser.data = LoomCompletionData(libraries: [library], trust: .app)
        browser.source = "Text(\"Example\")"
        browser.filter = .libraries
        browser.reload(searchChanged: false, sourcePending: false, previousEntry: nil)
        XCTAssertEqual(browser.rows.count, 2)
        if case let .header(title, count, imported, libraryName) = browser.rows[0] {
            XCTAssertEqual(title, "sample · group")
            XCTAssertEqual(count, 1)
            XCTAssertFalse(imported)
            XCTAssertEqual(libraryName, "sample")
        } else { XCTFail("expected section header") }
        XCTAssertNil(browser.selection(at: 0))
        let row = browser.selectedRow, requested = try XCTUnwrap(browser.selected?.entry)
        XCTAssertEqual(requested.qualifiedName, "sample.group.publicCall")
        XCTAssertEqual(browser.insertion(requested: requested, selectedRow: row)?.missingImport, "sample")
        XCTAssertEqual(browser.findRow(named: requested.name, kind: requested.kind), row)
        browser.source = "import sample\nText(\"Example\")"
        browser.reload(searchChanged: false, sourcePending: true, previousEntry: requested)
        XCTAssertEqual(browser.insertion(requested: requested, selectedRow: browser.selectedRow)?.entry.qualifiedName, requested.qualifiedName)
        XCTAssertNil(browser.insertion(requested: requested, selectedRow: browser.selectedRow)?.missingImport)
    }

    func testModuleResolverDisablesReuseAndReadsUpdatedEntries() {
        var module = "func initial() = 0"
        var reads = 0
        var browser = LibraryBrowserState()
        browser.source = "import sample from \"./sample.loom\"\nText(\"example\")"
        browser.data.moduleResolver = { path, _ in
            reads += 1
            return LoomModuleSource(id: path, text: module)
        }
        browser.query = "initial"
        browser.reload(searchChanged: false, sourcePending: false, previousEntry: nil)
        XCTAssertTrue(browser.visibleEntryNames.contains("sample.initial"))
        let readsBefore = reads
        XCTAssertTrue(browser.reload(searchChanged: true, sourcePending: false, previousEntry: nil))
        XCTAssertGreaterThan(reads, readsBefore)
        module = "func changed() = 0"
        browser.query = "changed"
        XCTAssertTrue(browser.reload(searchChanged: true, sourcePending: false, previousEntry: nil))
        XCTAssertTrue(browser.visibleEntryNames.contains("sample.changed"))
        XCTAssertFalse(browser.visibleEntryNames.contains("sample.initial"))
    }
}
