import AppKit
import XCTest
import LoomCompiler
import LoomUI
@testable import LoomTools

final class EditorTreeTests: XCTestCase {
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
