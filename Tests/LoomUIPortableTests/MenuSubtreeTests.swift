import LoomCore
@testable import LoomUI
import XCTest

final class MenuSubtreeTests: XCTestCase {
    func testSizingAndPointerInsets() {
        var item = LoomMenuEntry(title: "Item")
        item.menuHeightLimit = 80
        var uncapped = item
        uncapped.menuHeightLimit = 0
        let natural = CGSize(width: 50, height: 100)
        let sizing = LoomMenuSizing(natural: natural, minWidth: 100, maxHeight: 120, screenHeight: 300, entries: [item, uncapped])
        XCTAssertTrue(sizing.scrolls)
        XCTAssertEqual(sizing.size, CGSize(width: 100, height: 80))
        let rows = LoomMenuSubtree.pointerRows(rects: { _ in CGRect(origin: .zero, size: natural) },
            entries: [item], at: CGPoint(x: 4, y: 10), includingHighlight: true)
        XCTAssertEqual(rows.hovered, 0)
        XCTAssertNil(rows.highlighted)
    }

    func testSubmenuUpdateAndDismissal() {
        let source = NSObject()
        let leaf = LoomMenuEntry(title: "Leaf", hovers: true, source: source)
        var tree = [LoomMenuEntry(title: "Branch", submenu: [leaf])]
        XCTAssertTrue(LoomMenuSubtree.replaceSubmenu(&tree, source: source, with: [leaf]))
        let entries = tree[0].submenu
        let plan = LoomMenuSubtree.update(entries: entries, previous: [leaf], index: 1, childRow: nil, selected: 0, hovered: 0)
        XCTAssertEqual(plan.gainedSelected, 0)
        XCTAssertEqual(plan.gainedHovered, 0)
        let replaced = LoomMenuSubtree.update(entries: [leaf], previous: entries, index: 1, childRow: 0, selected: 1, hovered: 1)
        XCTAssertEqual(replaced.dismissFrom, 2)
        XCTAssertTrue(replaced.clearSelection && replaced.clearHover)
        XCTAssertEqual(LoomMenuSubtree.update(entries: [], previous: entries, index: 1, childRow: 0, selected: nil, hovered: nil).dismissFrom, 1)
        XCTAssertEqual(LoomMenuSubtree.path(levels: [nil, 2, 1], row: 0), [2, 1, 0])
        XCTAssertEqual(LoomMenuSubtree.dismiss(from: 1, count: 2, parentSelection: 2, parentRow: 2), true)
        guard case .schedule(0)? = LoomMenuSubtree.arm(0, current: nil, entries: entries, handlesHover: true) else { return XCTFail() }
    }
}
