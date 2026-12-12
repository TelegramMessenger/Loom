import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class PaletteKeyboardScrollTests: XCTestCase {
    func testFilterRanksLateMatchesAndKeepsCatalogOrderAtTheCutoff() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        let palette = EditorPalettePanel()
        let ties = (0..<90).map { EditorPaletteEntry(id: String($0), title: $0.isMultiple(of: 2) ? "Note Z" : "NOTE Z") }
        let exact = EditorPaletteEntry(id: "exact", title: "Note")
        let first = EditorPaletteEntry(id: "first", title: "Note Aé")
        let middle = EditorPaletteEntry(id: "middle", title: "Note B")
        let lateTie = EditorPaletteEntry(id: "late", title: "note ae\u{301}")
        let entries = ties + [middle, exact, first, lateTie]
        var picked: EditorPaletteEntry?
        palette.show(placeholder: "Search", emptyTitle: "No matches", entries: entries, parent: window) { picked = $0 }
        defer { palette.hide() }

        palette.setQuery("  nOTe ")
        XCTAssertEqual(palette.filtered, [exact, first, lateTie, middle] + ties.prefix(76))
        palette.move(-1)
        XCTAssertEqual(palette.selectedIndex, 79)
        palette.setQuery("note b")
        XCTAssertEqual(palette.selectedIndex, 0)
        XCTAssertEqual(palette.filtered, [middle])
        palette.setQuery("absent")
        XCTAssertTrue(palette.filtered.isEmpty)
        palette.setQuery("")
        XCTAssertEqual(palette.filtered, Array(entries.prefix(80)))
        palette.setQuery("note")
        palette.move(-1)
        XCTAssertEqual(palette.confirmSelection(), ties[75])
        XCTAssertEqual(picked, ties[75])
    }

    func testWrappedSelectionBecomesVisible() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        let palette = EditorPalettePanel()
        let entries = (0..<80).map { EditorPaletteEntry(id: "command-\($0)", title: "Command \($0)") }
        palette.show(placeholder: "Search", emptyTitle: "No matches", entries: entries, parent: window) { _ in }
        defer { palette.hide() }
        let panel = try XCTUnwrap(window.childWindows?.first)
        panel.contentView?.layoutSubtreeIfNeeded()
        func findList(in view: NSView) -> LoomView? {
            if let host = view as? LoomChromeHostView { return host.loomView }
            return view.subviews.lazy.compactMap { findList(in: $0) }.first
        }
        let list = try XCTUnwrap(findList(in: XCTUnwrap(panel.contentView)))
        for (delta, index) in [(-1, 79), (1, 0)] {
            palette.move(delta)
            let update = expectation(description: "Selection updated")
            DispatchQueue.main.async { update.fulfill() }
            wait(for: [update], timeout: 1)
            let row = try XCTUnwrap(list.element(id: "pal.\(index)"))
            let frame = list.absoluteFrame(row)
            XCTAssertEqual(palette.selectedIndex, index)
            XCTAssertGreaterThanOrEqual(frame.minY, list.bounds.minY)
            XCTAssertLessThanOrEqual(frame.maxY, list.bounds.maxY)
        }
    }
}
