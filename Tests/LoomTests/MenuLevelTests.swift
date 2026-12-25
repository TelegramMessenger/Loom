import LoomCore
import XCTest

final class MenuLevelTests: XCTestCase {
    private func row(_ title: String, more: Bool = false, enabled: Bool = true) -> LoomMenuEntry {
        LoomMenuEntry(title: title, enabled: enabled, submenu: more ? [LoomMenuEntry(title: "Child")] : [])
    }

    func testThePointerAndTheKeysHoldOneRowEach() {
        var level = LoomMenuLevel([row("Reply"), row("Mute", more: true), row("Pin")])
        level.selected = 0
        XCTAssertEqual(level.lit, 0)
        var move = level.move(over: (nil, nil), childRow: nil)
        XCTAssertEqual([level.selected, level.hovered, move.opening], [0, nil, nil], "a slider or the edge of the menu under the pointer")
        move = level.move(over: (1, 1), childRow: nil)
        XCTAssertEqual([level.selected, level.hovered, move.opening], [nil, 1, 1])
        level.selected = 1
        move = level.move(over: (1, nil), childRow: 1)
        XCTAssertEqual([level.selected, level.hovered, move.opening], [1, nil, nil], "the row of the open submenu stays lit")
        XCTAssertFalse(move.leavesSubmenu)
        move = level.move(over: (2, 2), childRow: 1)
        XCTAssertEqual([level.selected, level.hovered, move.opening], [nil, 2, nil])
        XCTAssertTrue(move.leavesSubmenu)
        XCTAssertEqual(level.lit, 2)
    }

    func testARowThatGetsASubmenuOpensIt() {
        let new = [row("Reply"), row("Mute", more: true)]
        var level = LoomMenuLevel([row("Reply"), row("Mute")])
        level.hovered = 1
        XCTAssertEqual(level.update(new, former: [0, 1], hovered: 1), .afterDelay(1))
        XCTAssertNil(level.update(new, former: [0, 1], hovered: 1), "it had one before")
        level = LoomMenuLevel([row("Reply"), row("Mute")])
        level.selected = 1
        XCTAssertEqual(level.update(new, former: [0, 1], hovered: 0), .now(1))
        XCTAssertNil(level.update([row("Reply"), row("Mute", more: true, enabled: false)], former: [0, nil], hovered: 1))
    }

    func testAnUpdateKeepsTheChosenRowWhereItGoes() {
        var level = LoomMenuLevel([row("A"), row("B")])
        level.selected = 0
        XCTAssertNil(level.update([row("New"), row("B"), row("A")], former: [nil, 1, 0], hovered: 1))
        XCTAssertEqual([level.selected, level.hovered], [2, 1])
        XCTAssertEqual(level.entries.map(\.title), ["New", "B", "A"])
        XCTAssertNil(level.update([row("New"), row("B"), LoomMenuEntry(title: "", separator: true)], former: [0, 1, 2], hovered: nil))
        XCTAssertNil(level.selected)
        level.selected = 1
        XCTAssertNil(level.update([row("New")], former: [0], hovered: nil))
        XCTAssertNil(level.selected)
    }
}
