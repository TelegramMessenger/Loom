import AppKit
import LoomCompiler
import XCTest
@testable import LoomUI

final class MenuPointerRowsTests: XCTestCase {
    private func makeMenu(_ entries: [LoomMenuEntry], height: CGFloat) throws -> LoomMenuPresenter {
        let doc = try LoomCompiler.compile("""
        state items = []
        state selected = -1
        VStack(spacing: 0) {
            Text("First").frame(width: 120, height: 30).id("menu.0")
            Text("Second").frame(width: 120, height: 30).id("menu.1")
        }
        """)
        let menu = LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { items in
            LoomView(document: doc, initialState: ["items": items], frame: NSRect(x: 0, y: 0, width: 180, height: height))
        }
        menu.onLevel = { [weak menu] _, _ in
            menu?.windows.first?.alphaValue = 0
            menu?.windows.first?.ignoresMouseEvents = true
        }
        return menu
    }

    private func show(_ menu: LoomMenuPresenter) throws -> NSWindow {
        let window = makeWindow(frame: NSRect(x: 100, y: 100, width: 300, height: 300))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        menu.show(event: click, from: try XCTUnwrap(window.contentView))
        return window
    }

    private func close(_ menu: LoomMenuPresenter, _ window: NSWindow) {
        menu.close()
        window.close()
    }

    func testRefreshingMenuRowsCancelsPendingHoverAndShortcut() throws {
        let source = NSObject()
        let copy = LoomMenuEntry(title: "Copy", key: "⌘C", hovers: true)
        let other = LoomMenuEntry(title: "Archive", hovers: true)
        let menu = try makeMenu([other, copy], height: 50)
        menu.rootSource = source
        var actions: [String] = []
        menu.onHover = { _, entry in actions.append(entry.title) }
        let picked = expectation(description: "Fresh shortcut")
        menu.onPick = { [weak menu] _ in
            actions.append(menu?.pickedRow?.entry.title ?? "")
            picked.fulfill()
        }
        let window = try show(menu)
        defer { close(menu, window) }
        let level = try XCTUnwrap(menu.levels.first)
        menu.arm(level, 1)
        let timer = try XCTUnwrap(level.hoverTimer)
        menu.invokeKeyEquivalent("⌘C")
        XCTAssertEqual(level.selected, 1)
        menu.update(source: source, entries: [copy, other])
        timer.fire()
        XCTAssertTrue(actions.isEmpty)
        menu.arm(level, 0)
        try XCTUnwrap(level.hoverTimer).fire()
        menu.invokeKeyEquivalent("⌘C")
        wait(for: [picked], timeout: 1)
        XCTAssertEqual(actions, ["Copy", "Copy"])
    }

    func testSpaceStaysInTheOpenMenuAndContinuesTypeSelect() throws {
        let menu = try makeMenu([LoomMenuEntry(title: "New Window"), LoomMenuEntry(title: "New Folder")], height: 50)
        let window = try show(menu)
        defer { close(menu, window) }
        func press(_ characters: String, _ code: UInt16) throws -> Bool {
            menu.handleKeyDown(keyPress(characters, code, in: window.windowNumber))
        }
        XCTAssertTrue(try press(" ", 49))
        for (characters, code): (String, UInt16) in [("n", 45), ("e", 14), ("w", 13), (" ", 49), ("f", 3)] {
            XCTAssertTrue(try press(characters, code))
        }
        XCTAssertEqual(menu.levels.first?.selected, 1)
    }

    func testASubmenuWaitsForAPointerThatIsOnItsWayToIt() throws {
        let menu = try makeMenu([LoomMenuEntry(title: "Mute", submenu: [LoomMenuEntry(title: "Hour")]), LoomMenuEntry(title: "Reply")], height: 60)
        let window = try show(menu)
        defer { close(menu, window) }
        let level = try XCTUnwrap(menu.levels.first)
        menu.presentSubmenu(from: level, row: 0)
        func point(_ row: Int, _ x: CGFloat) throws -> CGPoint {
            let rect = level.content.screenRect(level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.\(row)"))))
            return CGPoint(x: rect.minX + x, y: row == 0 ? rect.minY + 2 : rect.maxY - 2)
        }
        func rest(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        menu.pointerMoved(in: level, at: try point(0, 60))
        for left in [30, 10] as [CGFloat] {
            menu.pointerMoved(in: level, at: CGPoint(x: menu.levels[1].frame.minX - left, y: try point(1, 0).y))
            rest(0.2)
            XCTAssertEqual([menu.levels.count, level.hovered, level.selected], [2, 0, 0], "\(left)")
        }
        rest(0.4)
        XCTAssertEqual(menu.levels.count, 1, "a pointer that rests ends the wait")

        menu.presentSubmenu(from: level, row: 0)
        menu.pointerMoved(in: level, at: try point(0, 60))
        menu.pointerMoved(in: level, at: try point(1, 60))
        XCTAssertEqual(level.hovered, 1)
        rest(0.2)
        XCTAssertEqual(menu.levels.count, 1, "a pointer that goes down leaves at once")
    }

    func testRefreshingMenuRowsDoesNotHandASubmenuToAnotherRow() throws {
        let source = NSObject()
        var finish: (([LoomMenuEntry]) -> Void)?
        let move = LoomMenuEntry(title: "Move", submenu: [LoomMenuEntry(title: "Work")])
        let mute = LoomMenuEntry(title: "Mute", submenu: [LoomMenuEntry(title: "1 hour")])
        let folders = LoomMenuEntry(title: "Folders", loadSubmenu: { finish = $0 })
        let menu = try makeMenu([move, mute], height: 60)
        menu.rootSource = source
        let window = try show(menu)
        defer { close(menu, window) }
        let level = try XCTUnwrap(menu.levels.first)
        menu.presentSubmenu(from: level, row: 0)
        XCTAssertEqual(menu.levels.count, 2)
        menu.update(source: source, entries: [move, mute])
        XCTAssertEqual(menu.levels.count, 2)
        menu.update(source: source, entries: [mute, move])
        XCTAssertEqual(menu.levels.count, 1)

        menu.update(source: source, entries: [folders, mute])
        menu.presentSubmenu(from: level, row: 0)
        menu.update(source: source, entries: [LoomMenuEntry(title: "Copy"), folders])
        try XCTUnwrap(finish)([LoomMenuEntry(title: "Archive")])
        XCTAssertTrue(level.entries[0].submenu.isEmpty)
        XCTAssertEqual(menu.levels.count, 1)

        func activate(_ row: Int) {
            menu.select(level, row)
            menu.activate(level, row: row, byMouse: false)
        }
        menu.update(source: source, entries: [LoomMenuEntry(title: "Teams", loadSubmenu: { _ in }), folders])
        activate(1)
        let earlier = try XCTUnwrap(finish)
        finish = nil
        activate(0)
        activate(1)
        let complete = try XCTUnwrap(finish)
        earlier([LoomMenuEntry(title: "Old")])
        XCTAssertTrue(level.entries[1].submenu.isEmpty)
        XCTAssertEqual(menu.levels.count, 1)
        complete([LoomMenuEntry(title: "Work")])
        XCTAssertNil(level.entries[1].loadSubmenu)
        XCTAssertEqual(menu.levels.last?.parentRow, 1)
        complete([LoomMenuEntry(title: "Archive")])
        XCTAssertEqual(level.entries[1].submenu.first?.title, "Work")
    }

    func testPointerRowsKeepEntryOrderAndFirstDuplicate() throws {
        let view = try rendered("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 26, height: 24).background(.surface).offset(x: 55, y: 30).id("menu.2")
            Rect().frame(width: 56, height: 30).background(.surface).offset(x: 0, y: 30).id("menu.2")
            Rect().frame(width: 35, height: 24).background(.surface).offset(x: 8, y: 32).id("menu.3")
            Rect().frame(width: 31, height: 25).background(.surface).offset(x: 12, y: 35).id("menu.1")
            Rect().frame(width: 32, height: 21).background(.surface).id("menu.0")
            Rect().frame(width: 32, height: 8).background(.surface).offset(x: 55, y: 65).id("menu.4")
        }.fillWidth().fillHeight()
        """, width: 120, height: 100, trust: .app)
        var inert = LoomMenuEntry(title: "Inert")
        inert.inert = true
        let entries = [LoomMenuEntry(title: "First"), LoomMenuEntry(title: "Disabled", enabled: false), LoomMenuEntry(title: "Duplicate"), inert, LoomMenuEntry(title: "", separator: true)]

        func reference(_ point: CGPoint, highlight: Bool) -> Int? {
            entries.indices.first { index in
                guard entries[index].selectable, let row = view.element(id: "menu.\(index)") else { return false }
                return view.rect(of: row).insetBy(dx: highlight ? 5 : 0, dy: highlight ? 1 : 0).contains(point)
            }
        }

        func hit(_ x: CGFloat, _ y: CGFloat) -> (Int?, Int?) {
            let rows = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: CGPoint(x: x, y: y), includingHighlight: true)
            return (rows.hovered, rows.highlighted)
        }
        XCTAssertEqual(hit(15, 42).0, 1)
        XCTAssertEqual(hit(65, 42).0, 2)
        XCTAssertNil(hit(3, 42).0)
        XCTAssertNil(hit(64, 69).0)
        XCTAssertNil(hit(12, 25).0)
        XCTAssertEqual(hit(2, 8).0, 0)
        XCTAssertNil(hit(2, 8).1)

        for y in 0..<75 {
            for x in 0..<95 {
                let point = CGPoint(x: x, y: y)
                let both = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: point, includingHighlight: true)
                let hover = LoomMenuPresenter.pointerRows(in: view, entries: entries, at: point, includingHighlight: false)
                XCTAssertEqual(both.hovered, reference(point, highlight: false))
                XCTAssertEqual(both.highlighted, reference(point, highlight: true))
                XCTAssertEqual(hover.hovered, both.hovered)
                XCTAssertNil(hover.highlighted)
            }
        }
    }
}
