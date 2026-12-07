import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import LoomTools

final class EditorTreeCellTests: XCTestCase {
    func testScrollingRefreshesTheLabelsAndColorsInEachColumn() throws {
        let statements = (0..<48).map { index in
            "Text(\"Entry\").id(\"entry.\(index)\")" + (index.isMultiple(of: 3) ? ".hidden()" : "")
        }
        let source = "VStack {\n" + statements.joined(separator: "\n") + "\n}"
        let frame = NSRect(x: 0, y: 0, width: 650, height: 200)
        let preview = LoomView(document: try LoomCompiler.compile(source), frame: frame)
        preview.updateNow()
        let tree = EditorTree()
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = tree.scroll
        tree.preview = preview
        tree.setVisible(true)
        tree.outline.expandItem(nil, expandChildren: true)
        for row in [1, 31, 39, 2, 1] {
            tree.outline.scrollRowToVisible(row)
            tree.scroll.layoutSubtreeIfNeeded()
            let item = try XCTUnwrap(tree.outline.item(atRow: row) as? Element)
            let label = try XCTUnwrap(tree.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTextField)
            let flags = try XCTUnwrap(tree.outline.view(atColumn: 3, row: row, makeIfNecessary: true) as? NSTextField)
            XCTAssertEqual(label.stringValue, tree.label(item))
            XCTAssertEqual(flags.stringValue, tree.flags(item))
            XCTAssertEqual(label.textColor, item.style.hidden || !item.rendered ? .secondaryLabelColor : .labelColor)
            XCTAssertEqual(flags.textColor, .secondaryLabelColor)
        }
    }
}
