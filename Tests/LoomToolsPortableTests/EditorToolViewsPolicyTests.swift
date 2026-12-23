import Foundation
import LoomTools
import XCTest

final class EditorToolViewsPolicyTests: XCTestCase {
    func testRowSelectionPillRequiresActiveStateAndMinimumInsetSize() {
        let wide = CGRect(x: 0, y: 0, width: 120, height: 28)
        XCTAssertNil(EditorToolViewsPolicy.rowSelectionPill(bounds: wide, selected: false, hovered: false))
        XCTAssertEqual(
            EditorToolViewsPolicy.rowSelectionPill(bounds: wide, selected: true, hovered: false),
            CGRect(x: 8, y: 1.5, width: 104, height: 25)
        )
        XCTAssertEqual(
            EditorToolViewsPolicy.rowSelectionPill(bounds: wide, selected: false, hovered: true),
            CGRect(x: 8, y: 1.5, width: 104, height: 25)
        )
        let narrow = CGRect(x: 0, y: 0, width: 20, height: 6)
        XCTAssertNil(EditorToolViewsPolicy.rowSelectionPill(bounds: narrow, selected: true, hovered: true))
    }

    func testItemSecondaryVisibilityFollowsSelectionAndHover() {
        let emptySelected = EditorToolViewsPolicy.itemSecondaryVisibility(subtitle: "", selected: true, hovered: true)
        XCTAssertTrue(emptySelected.isSubtitleHidden)
        XCTAssertTrue(emptySelected.isInlineDetailHidden)

        let selected = EditorToolViewsPolicy.itemSecondaryVisibility(subtitle: "Detail", selected: true, hovered: true)
        XCTAssertFalse(selected.isSubtitleHidden)
        XCTAssertTrue(selected.isInlineDetailHidden)

        let hovered = EditorToolViewsPolicy.itemSecondaryVisibility(subtitle: "Detail", selected: false, hovered: true)
        XCTAssertTrue(hovered.isSubtitleHidden)
        XCTAssertFalse(hovered.isInlineDetailHidden)

        let idle = EditorToolViewsPolicy.itemSecondaryVisibility(subtitle: "Detail", selected: false, hovered: false)
        XCTAssertTrue(idle.isSubtitleHidden)
        XCTAssertTrue(idle.isInlineDetailHidden)
    }

    func testSectionHeaderPresentation() {
        let first = EditorToolViewsPolicy.sectionHeader(title: "components", count: 12, collapsed: true, isFirst: true)
        XCTAssertEqual(first.topOffset, 1)
        XCTAssertEqual(first.title, "COMPONENTS")
        XCTAssertEqual(first.countText, "12")
        XCTAssertEqual(first.chevronSymbol, "chevron.right")

        let next = EditorToolViewsPolicy.sectionHeader(title: "demos", count: 3, collapsed: false, isFirst: false)
        XCTAssertEqual(next.topOffset, 4)
        XCTAssertEqual(next.title, "DEMOS")
        XCTAssertEqual(next.countText, "3")
        XCTAssertEqual(next.chevronSymbol, "chevron.down")
    }
}
