import AppKit
import XCTest
import LoomCompiler
import LoomUI
@testable import LoomTools

final class EditorTreeTests: XCTestCase {
    func testRefreshUpdatesExistingCellsAndPreservesSelection() throws {
        let doc = try LoomCompiler.compile("""
        state wide = false
        VStack {
            Text("Title").id(wide ? "wide" : "narrow").frame(width: wide ? 200 : 80, height: 24)
            Text("Details").id("subtitle").hidden(wide)
            for i in range(24) { Text(str(i)) }
            Text("End").id(wide ? "lastWide" : "lastNarrow")
        }
        """)
        let frame = NSRect(x: 0, y: 0, width: 800, height: 240)
        let view = LoomView(document: doc, frame: frame)
        view.updateNow()
        let tree = EditorTree()
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tree.scroll
        defer { window.close() }
        tree.preview = view
        tree.setVisible(true)
        let title = try XCTUnwrap(view.element(id: "narrow"))
        let subtitle = try XCTUnwrap(view.element(id: "subtitle"))
        tree.reveal(title)
        let outline = tree.outline
        outline.expandItem(nil, expandChildren: true)
        tree.scroll.layoutSubtreeIfNeeded()
        let row = outline.row(forItem: title)
        let end = outline.row(forItem: try XCTUnwrap(view.element(id: "lastNarrow")))
        XCTAssertGreaterThan(end, outline.rows(in: outline.visibleRect).length)
        func cell(_ column: Int, _ row: Int) throws -> NSTextField {
            try XCTUnwrap(outline.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTextField)
        }
        let initialGeneration = view.runtime.hierarchyGeneration
        for wide in [false, true, false] {
            view.runtime.set("wide", .bool(wide))
            view.updateNow()
            tree.reload()
            tree.scroll.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.runtime.hierarchyGeneration, initialGeneration)
            XCTAssertTrue(tree.selected === title)
            XCTAssertEqual(outline.selectedRow, row)
            XCTAssertEqual(try cell(0, row).stringValue, wide ? "text #wide" : "text #narrow")
            XCTAssertTrue(try cell(1, row).stringValue.hasSuffix(wide ? "200×24" : "80×24"))
            XCTAssertEqual(try cell(2, row).stringValue, String(EditorTree.layerCount(title)))
            let detail = outline.row(forItem: subtitle)
            XCTAssertEqual(try cell(3, detail).stringValue, tree.flags(subtitle))
            XCTAssertEqual(try cell(0, detail).textColor, wide ? .secondaryLabelColor : .labelColor)
            XCTAssertFalse(NSLocationInRange(end, outline.rows(in: outline.visibleRect)))
            outline.scrollRowToVisible(end)
            tree.scroll.layoutSubtreeIfNeeded()
            XCTAssertEqual(try cell(0, end).stringValue, wide ? "text #lastWide" : "text #lastNarrow")
        }
    }

    func testRefreshTracksRealizedListRows() throws {
        let doc = try LoomCompiler.compile("""
        ScrollView {
            List { for i in range(500) { Text(str(i)).frame(height: 40) } }
        }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 320, height: 360))
        view.updateNow()
        let rows = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let kept = try XCTUnwrap(rows.children.first)
        let tree = EditorTree()
        tree.preview = view
        tree.setVisible(true)
        tree.reveal(kept)
        let outline = tree.outline
        let count = outline.numberOfRows
        let added = try XCTUnwrap(view.runtime.realize(rows, row: 400))
        tree.reload()
        XCTAssertGreaterThan(outline.numberOfRows, count)
        XCTAssertGreaterThanOrEqual(outline.row(forItem: added), 0)
        view.runtime.unrealize(rows, row: 400)
        tree.reload()
        XCTAssertEqual(outline.numberOfRows, count)
        XCTAssertEqual(outline.row(forItem: added), -1)
        XCTAssertTrue(tree.selected === kept)
        XCTAssertEqual(outline.selectedRow, outline.row(forItem: kept))
    }

    func testRefreshFollowsRowReorderingAndBranchReplacementAtTheSameSize() throws {
        let doc = try LoomCompiler.compile("""
        state rows = ["a", "b", "c"]
        state other = false
        VStack {
            for item in rows key item { Text(item).id(item) }
            if other { Text("Other").id("second") } else { Text("First").id("first") }
        }
        """)
        let view = LoomView(document: doc)
        view.updateNow()
        let tree = EditorTree()
        tree.preview = view
        tree.setVisible(true)
        let outline = tree.outline
        outline.expandItem(nil, expandChildren: true)
        let count = outline.numberOfRows
        let loop = try XCTUnwrap(view.elements { $0.kind == .forEach }.first)
        let a = try XCTUnwrap(view.element(id: "a"))
        let b = try XCTUnwrap(view.element(id: "b"))
        let first = outline.row(forItem: a)
        tree.reveal(a)
        XCTAssertTrue(view.runtime.moveRow(loop, from: 0, to: 1))
        view.updateNow()
        tree.reload()
        XCTAssertEqual(outline.numberOfRows, count)
        XCTAssertEqual(outline.row(forItem: b), first)
        XCTAssertTrue(tree.selected === a)
        XCTAssertEqual(outline.selectedRow, outline.row(forItem: a))

        let last = outline.row(forItem: try XCTUnwrap(view.element(id: "first")))
        view.runtime.set("other", .bool(true))
        view.updateNow()
        tree.reload()
        XCTAssertEqual(outline.numberOfRows, count)
        XCTAssertGreaterThanOrEqual(last, 0)
        XCTAssertEqual(outline.row(forItem: try XCTUnwrap(view.element(id: "second"))), last)
    }

    func testRefreshKeepsTheUsersCollapsedBranch() throws {
        _ = NSApplication.shared
        let document = try LoomCompiler.compile("""
        VStack {
            VStack { Text("First") }.id("group")
            Text("Second")
        }
        """)
        let view = LoomView(document: document)
        view.updateNow()
        let tree = EditorTree()
        tree.preview = view
        tree.setVisible(true)
        let group = try XCTUnwrap(view.element(id: "group"))
        XCTAssertTrue(tree.outline.isItemExpanded(group))
        tree.outline.collapseItem(group)
        let rowCount = tree.outline.numberOfRows
        tree.reload()
        XCTAssertFalse(tree.outline.isItemExpanded(group))
        XCTAssertEqual(tree.outline.numberOfRows, rowCount)

        let otherView = LoomView(document: document)
        otherView.updateNow()
        tree.preview = otherView
        let otherGroup = try XCTUnwrap(otherView.element(id: "group"))
        XCTAssertTrue(tree.outline.isItemExpanded(otherGroup))
    }
}
