@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class HostMenuCourseTests: HostMenuTestCase {
    private func show(_ items: String, then later: String = "[]", at point: CGPoint = CGPoint(x: 40, y: 30), rightToLeft: Bool = false) throws -> Screen {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on later() { ui.menuUpdate(\(later)) }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", \(items)) }
        """, rightToLeft: rightToLeft)
        click(screen, point, button: 1)
        return screen
    }

    private func titles(_ screen: Screen) -> [[String]] { screen.hostMenu?.levels.map { $0.entries.map(\.title) } ?? [] }
    private func selected(_ screen: Screen) -> [Int?] { screen.hostMenu?.levels.map(\.selected) ?? [] }
    private func rest(_ screen: Screen, on row: Int, of level: Int = 0, until time: Double) throws {
        screen.move(try middle(screen, level, row), held: false)
        screen.frame(size, scale: 1, time: time)
    }

    private let two = """
    [["title": "Mute", "id": "mute", "items": ["Hour", "Day"]], ["title": "Move", "id": "move", "items": ["Work", "Home"]]]
    """

    func testScrollingAMenuLeavesItsSubmenuOpen() throws {
        let screen = try show("[[\"title\": \"More\", \"items\": [\"One\", \"Two\"]]] + map(range(40), i => \"Row \" + str(i))")
        try rest(screen, on: 0, until: 0.2)
        XCTAssertEqual(titles(screen).count, 2)
        screen.scroll(try middle(screen, 0, 0), dx: 0, dy: -60, precise: true)
        XCTAssertEqual(screen.hostMenu?.levels.first?.scroll, 60)
        let child = try XCTUnwrap(titles(screen).firstIndex(of: ["One", "Two"]))
        try rest(screen, on: 1, of: child, until: 0.6)
        XCTAssertEqual(titles(screen).count, 2)
        try rest(screen, on: 5, until: 0.9)
        XCTAssertEqual(titles(screen).count, 1)
    }

    func testARowChosenByKeyStaysChosenWhenThePointerFindsNoRow() throws {
        let screen = try show("""
        ["Reply", ["title": "Tiles", "strip": [["id": "like", "media": "emoji:like"]]], ["title": "Volume", "id": "vol", "slider": ["min": 0, "max": 1, "value": 0.5]], "Pin"]
        """)
        try rest(screen, on: 3, until: 0.1)
        for _ in 0..<2 { XCTAssertTrue(screen.takes("up", modifiers: 0)) }
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertEqual(selected(screen), [0])
        screen.exit()
        XCTAssertEqual(selected(screen), [0])
        for row in [1, 2] {
            try rest(screen, on: row, until: 0.2)
            XCTAssertEqual(selected(screen), [0], "row \(row)")
        }
        screen.move(CGPoint(x: 390, y: 290), held: false)
        XCTAssertEqual(selected(screen), [0])
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["pick 0"])
    }

    func testReturnNeedsAChosenRow() throws {
        let screen = try show("[\"Reply\", \"Pin\", \"Delete\"]")
        try rest(screen, on: 1, until: 0.1)
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered(), [])
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), ["pick 2"])
    }

    func testARowUnderAStillPointerOpensTheSubmenuItGets() throws {
        let screen = try show("[\"Reply\", [\"title\": \"Move\", \"id\": \"move\"]]", then: "[\"Reply\", [\"title\": \"Move\", \"id\": \"move\", \"items\": [\"Work\"]]]")
        try rest(screen, on: 1, until: 1)
        screen.send("later")
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertEqual(titles(screen), [["Reply", "Move"]])
        screen.frame(size, scale: 1, time: 1.2)
        XCTAssertEqual(titles(screen), [["Reply", "Move"], ["Work"]])
        let byKey = try show("[\"Reply\", [\"title\": \"Move\", \"id\": \"move\"]]", then: "[\"Reply\", [\"title\": \"Move\", \"id\": \"move\", \"items\": [\"Work\"]]]")
        XCTAssertTrue(byKey.takes("up", modifiers: 0))
        byKey.send("later")
        XCTAssertEqual(titles(byKey), [["Reply", "Move"], ["Work"]])
    }

    func testAnUpdateDoesNotStopTheSubmenuThatIsAboutToOpen() throws {
        let screen = try show(two, then: two)
        try rest(screen, on: 0, until: 0.2)
        XCTAssertEqual(titles(screen).last, ["Hour", "Day"])
        screen.move(try middle(screen, 0, 1), held: false)
        screen.send("later")
        XCTAssertEqual(titles(screen).last, ["Hour", "Day"])
        screen.frame(size, scale: 1, time: 0.5)
        XCTAssertEqual(titles(screen).last, ["Work", "Home"])
        let levels = try XCTUnwrap(screen.hostMenu).levels
        XCTAssertEqual(levels[1].frame.minY, levels[0].frame(of: 1).minY - 8)
    }

    func testAnUpdateMayTakeRowsAwayUnderAStillPointer() throws {
        let screen = try show("[\"Reply\", \"Pin\", \"Delete\"]", then: "[\"Reply\"]"), frame = try XCTUnwrap(screen.hostMenu?.levels.first).frame
        for point in [try middle(screen, 0, 2), CGPoint(x: frame.midX, y: frame.minY + 1)] {
            screen.updateMenu(["Reply", "Pin", "Delete"].map(Value.string))
            screen.move(point, held: false)
            screen.send("later")
            XCTAssertEqual(titles(screen), [["Reply"]])
            XCTAssertNil(try XCTUnwrap(screen.hostMenu?.levels.first).state.hovered)
        }
    }

    func testARowThatAnUpdateSwitchesOffIsNoLongerChosen() throws {
        func items(_ enabled: Bool) -> String { "[\"Reply\", [\"title\": \"Pin\", \"id\": \"pin\", \"enabled\": \(enabled)]]" }
        let screen = try show(items(true), then: items(false))
        XCTAssertTrue(screen.takes("up", modifiers: 0))
        XCTAssertEqual(selected(screen), [1])
        screen.send("later")
        XCTAssertEqual(selected(screen), [nil])
    }

    func testARowThatAnUpdateSwitchesOffClosesItsSubmenu() throws {
        let screen = try show(two, then: two.replacingOccurrences(of: "\"id\": \"mute\"", with: "\"id\": \"mute\", \"enabled\": false"))
        try rest(screen, on: 0, until: 0.2)
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertEqual(selected(screen), [0, 0])
        screen.send("later")
        XCTAssertEqual(titles(screen), [["Mute", "Move"]])
        XCTAssertEqual(selected(screen), [nil])
        XCTAssertTrue(screen.takes("enter", modifiers: 0))
        XCTAssertEqual(delivered(), [])
    }

    func testARowThatAnUpdatePutsUnderAStillPointerIsLitAndOpensItsSubmenu() throws {
        let screen = try show("[\"Reply\"]", then: "[\"Reply\", [\"title\": \"Move\", \"id\": \"move\", \"items\": [\"Work\"]]]"), frame = try XCTUnwrap(screen.hostMenu?.levels.first).frame
        screen.move(CGPoint(x: frame.midX, y: frame.maxY + 10), held: false)
        screen.send("later")
        XCTAssertEqual(try XCTUnwrap(screen.hostMenu?.levels.first).state.hovered, 1)
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(titles(screen), [["Reply", "Move"], ["Work"]])
    }

    func testTheSameListLeavesASubmenuOpenWhenTwoRowsShareAnID() throws {
        let mute = "[\"title\": \"Mute\", \"id\": 0, \"items\": [\"Hour\"]]", both = "[\"Reply\", \(mute)]"
        for later in [both, "[\(mute)]", "[\"Reply\", \"Pin\", \(mute)]"] {
            let screen = try show(both, then: later)
            try rest(screen, on: 1, until: 0.2)
            XCTAssertEqual(titles(screen), [["Reply", "Mute"], ["Hour"]])
            screen.send("later")
            XCTAssertEqual(titles(screen).last, ["Hour"], later)
            XCTAssertEqual(selected(screen).first, titles(screen)[0].firstIndex(of: "Mute"), later)
        }
    }

    func testASubmenuAboutToOpenFollowsItsRowThatAnUpdateMoves() throws {
        let mute = "[\"title\": \"Mute\", \"id\": \"mute\", \"items\": [\"Hour\"]]"
        let screen = try show("[\"Reply\", [\"separator\": true], \(mute)]", then: "[\"Reply\", \(mute)]"), row = try XCTUnwrap(screen.hostMenu?.levels.first).frame(of: 2)
        screen.move(CGPoint(x: row.midX, y: row.minY + 4), held: false)
        screen.send("later")
        XCTAssertEqual(try XCTUnwrap(screen.hostMenu?.levels.first).state.hovered, 1)
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertEqual(titles(screen), [["Reply", "Mute"], ["Hour"]])
    }

    func testASubmenuWithoutRoomOnEitherSideLeavesItsParentInReach() throws {
        let screen = try open("on picked(id) {}\nRect().fillWidth().fillHeight().onMenu { ui.menu(\"picked\", \(two)) }"), narrow = CGSize(width: 200, height: 300)
        screen.frame(narrow, scale: 1, time: 0)
        click(screen, CGPoint(x: 4, y: 4), button: 1)
        screen.move(try middle(screen, 0, 0), held: false)
        screen.frame(narrow, scale: 1, time: 0.2)
        let levels = try XCTUnwrap(screen.hostMenu).levels
        XCTAssertEqual(levels.count, 2)
        XCTAssertGreaterThan(levels[1].frame.minX, levels[0].frame.minX + 20)
        XCTAssertLessThanOrEqual(levels[1].frame.maxX, narrow.width - 4)
    }

    func testTheLitRowIsTheChosenOneOrTheOneUnderThePointer() throws {
        func picture(_ steps: [String]) throws -> Data {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            let screen = try open("Rect().fillWidth().fillHeight().onMenu { ui.menu(\"picked\", [\"Reply\", \"Pin\", \"Delete\"]) }")
            XCTAssertTrue(try Desktop.run(screen, Options(["menu.loom", "--scale", "1", "--menu", "40,30"] + steps + ["--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let hovered = try picture(["--hover", "60,77"])
        XCTAssertEqual(hovered, try picture(["--key", "down", "--key", "down"]))
        XCTAssertNotEqual(hovered, try picture(["--key", "down"]))
        XCTAssertNotEqual(hovered, try picture([]))
    }

    func testNearTheBottomTheMenuMovesUpOnlyAsFarAsNeeded() throws {
        let point = CGPoint(x: 100, y: 270), frame = try XCTUnwrap(show("[\"Reply\", \"Pin\", \"Delete\"]", at: point).hostMenu?.levels.first?.frame)
        XCTAssertEqual(frame.minX, point.x)
        XCTAssertEqual(frame.maxY, size.height - 4)
        XCTAssertGreaterThan(frame.maxY, point.y)
    }

    func testTheFirstRowOfASubmenuStandsBesideTheRowThatOpensIt() throws {
        for rightToLeft in [false, true] {
            let screen = try show("[\"Reply\", \"Pin\", [\"title\": \"Mute\", \"subtitle\": \"For an hour\", \"items\": [\"Hour\", \"Day\"]]]", at: CGPoint(x: rightToLeft ? 360 : 40, y: 30), rightToLeft: rightToLeft)
            try rest(screen, on: 2, until: 0.2)
            let levels = try XCTUnwrap(screen.hostMenu).levels, row = levels[0].frame(of: 2)
            XCTAssertGreaterThan(row.height, 28)
            XCTAssertEqual(levels.last?.frame.minY, row.minY + 20 - row.height)
            XCTAssertEqual(rightToLeft ? levels.last?.frame.maxX : levels.last?.frame.minX, rightToLeft ? row.minX + 5 : row.maxX - 5)
        }
    }
}
