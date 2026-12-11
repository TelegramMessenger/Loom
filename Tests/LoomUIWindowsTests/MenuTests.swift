import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomPlatform
import LoomWindows
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class MenuTests: PixelTestCase {
    private enum Message {
        static let mouseActivate: UInt32 = 0x0021
        static let hitTest: UInt32 = 0x0084
        static let frameDown: UInt32 = 0x00A1
        static let noActivate: Int64 = 3
        static let client: Int64 = 1
        static let transparent: Int64 = -1
    }

    private var window: LoomHostWindow!
    private var opener: LoomView!
    private var menus: [LoomMenuPresenter] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        opener = LoomView(document: try LoomCompiler.compile("VStack { }.fillWidth().fillHeight()"), frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = opener
        try window.show(activate: false)
    }

    override func tearDown() {
        LoomHostWindow.lastWindowClosed = nil
        for menu in menus { menu.close() }
        menus = []
        window.close()
        window = nil
        opener = nil
        super.tearDown()
    }

    private static let page = """
    state items = []
    state selected = -1
    state hovered = -1
    VStack(spacing: 0) {
        Rect().frame(width: 120, height: 30).id("menu.0").onTap { emit("menuPick", 0) }
        Rect().frame(width: 120, height: 30).id("menu.1").onTap { emit("menuPick", 1) }
        Rect().frame(width: 120, height: 30).id("menu.2").onTap { emit("menuPick", 2) }
    }
    """

    private func menu(_ entries: [LoomMenuEntry]? = nil, backdrop: LoomMenuPanel.Backdrop = .veil, appearMode: LoomMenuPresenter.AppearMode = .click) throws -> LoomMenuPresenter {
        let document = try LoomCompiler.compile(Self.page)
        let entries = entries ?? [LoomMenuEntry(title: "First"), LoomMenuEntry(title: "Second"), LoomMenuEntry(title: "Third")]
        let menu = LoomMenuPresenter(entries: entries, style: .init(backdrop: backdrop, dark: false, fill: red), appearMode: appearMode) { _ in
            LoomView(document: document)
        }
        menus.append(menu)
        return menu
    }

    private func withSubmenu() -> [LoomMenuEntry] {
        [LoomMenuEntry(title: "First"), LoomMenuEntry(title: "More", submenu: [LoomMenuEntry(title: "Inner"), LoomMenuEntry(title: "Other")]), LoomMenuEntry(title: "Third", enabled: false)]
    }

    private func event(_ type: LoomInputEvent.EventType, _ point: CGPoint, in target: LoomWindow? = nil) -> LoomInputEvent {
        LoomInputEvent(type: type, locationInWindow: point, timestamp: ProcessInfo.processInfo.systemUptime, window: target ?? window)
    }

    private func open(_ menu: LoomMenuPresenter, at point: CGPoint = CGPoint(x: 40, y: 40)) throws -> LoomMenuPresenter.Level {
        menu.show(event: event(.rightMouseDown, point), from: opener)
        return try XCTUnwrap(menu.levels.first)
    }

    private func press(_ keyCode: UInt16, _ characters: String = "", _ modifiers: LoomInputEvent.ModifierFlags = []) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: ProcessInfo.processInfo.systemUptime, window: window, modifierFlags: modifiers, keyCode: keyCode, characters: characters, charactersIgnoringModifiers: characters))
    }

    private func send(_ type: LoomInputEvent.EventType, _ point: CGPoint, in target: LoomWindow) {
        (target as? LoomHostWindow)?.sendEvent(event(type, point, in: target))
    }

    private func middle(of row: Int, in level: LoomMenuPresenter.Level) throws -> CGPoint {
        let rect = level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.\(row)")))
        return level.content.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    private func pump(_ milliseconds: Int32 = 60) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func wait(_ done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        for _ in 0..<100 where !done() { try pump(20) }
        XCTAssertTrue(done(), file: file, line: line)
    }

    private func native(_ level: LoomMenuPresenter.Level) throws -> LoomHostWindow {
        try XCTUnwrap(level.popup.popupWindow as? LoomHostWindow)
    }

    func testTheMenuOpensInItsOwnWindowAtThePointer() throws {
        let menu = try menu()
        let level = try open(menu)
        let popup = try native(level)
        XCTAssertFalse(popup === window)
        XCTAssertTrue(popup.isVisible)
        XCTAssertFalse(popup.canBecomeKey)
        let corner = window.convertPoint(toScreen: CGPoint(x: 40, y: 40))
        XCTAssertEqual(level.frame, CGRect(origin: corner, size: CGSize(width: 120, height: 90)))
        XCTAssertEqual(menu.menuFrame, level.frame)
        let margin = LoomMenuPanel.shadowMargin
        XCTAssertEqual(level.panel.frame, CGRect(x: margin, y: margin, width: 120, height: 90))
        try pump()
        let placed = popup.convertPoint(toScreen: CGPoint(x: margin, y: margin))
        XCTAssertEqual(placed.x, corner.x, accuracy: 1)
        XCTAssertEqual(placed.y, corner.y, accuracy: 1)
        XCTAssertEqual(popup.contentSize.width, 120 + margin * 2, accuracy: 1)
        XCTAssertEqual(popup.contentSize.height, 90 + margin * 2, accuracy: 1)
    }

    func testOnlyThePanelTakesThePointerAndNothingTakesTheKeyboard() throws {
        let level = try open(try menu())
        let popup = try native(level)
        func hit(_ x: CGFloat, _ y: CGFloat) throws -> Int64 {
            let scale = popup.backingScaleFactor
            let left = Int64((x * scale).rounded()) & 0xFFFF, top = Int64((y * scale).rounded()) & 0xFFFF
            return try popup.native.send(Message.hitTest, 0, left | top << 16)
        }
        let frame = level.frame
        XCTAssertEqual(try hit(frame.midX, frame.midY), Message.client)
        XCTAssertEqual(try hit(frame.minX - 5, frame.midY), Message.transparent)
        XCTAssertEqual(try hit(frame.midX, frame.maxY + 5), Message.transparent)
        XCTAssertEqual(try popup.native.send(Message.mouseActivate, 0, 0), Message.noActivate)
        menus[0].close()
        XCTAssertEqual(try hit(frame.midX, frame.midY), Message.transparent)
    }

    func testThePanelIsDrawnWithItsFillAndRoundCorners() throws {
        let level = try open(try menu())
        let popup = try native(level)
        try wait { level.panel.layer?.animation(forKey: "bubble.transform") == nil }
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(popup.native.root, 2000) }
        let scale = popup.backingScaleFactor
        let width = Int((popup.contentSize.width * scale).rounded())
        func red(_ x: CGFloat, _ y: CGFloat) -> UInt32 {
            let index = Int((y * scale).rounded()) * width + Int((x * scale).rounded())
            return pixels.indices.contains(index) ? pixels[index] >> 16 & 0xFF : 0
        }
        let panel = level.panel.frame
        XCTAssertEqual(red(panel.minX + 4, panel.midY), 255)
        XCTAssertEqual(red(panel.minX + 0.5, panel.minY + 0.5), 0)
        XCTAssertEqual(red(panel.minX - 10, panel.midY), 0)
    }

    func testGlassAndBlurShowWhatIsBehindTheMenu() throws {
        for backdrop in [LoomMenuPanel.Backdrop.glass, .blur, .veil] {
            let level = try open(try menu(backdrop: backdrop))
            let layer = try XCTUnwrap(level.panel.subviews.first?.layer)
            let sees = try native(level).native.useHostBackdrop()
            XCTAssertEqual(layer.backdropFilter?.behindWindow, backdrop != .veil && sees ? true : nil)
            XCTAssertEqual(layer.backgroundColor?.alpha ?? 0, backdrop == .veil ? 0 : sees ? 0.8 : 1, accuracy: 0.01)
            try pump()
        }
    }

    func testAMenuIsOpaqueWhereItCannotSeeBehind() throws {
        let make = window.makePopup
        window.makePopup = {
            let popup = make?()
            popup?.popupWindow.seeBehind = { false }
            return popup
        }
        let level = try open(try menu(backdrop: .glass))
        let layer = try XCTUnwrap(level.panel.subviews.first?.layer)
        XCTAssertNil(layer.backdropFilter)
        XCTAssertEqual(layer.backgroundColor?.alpha, 1)
    }

    func testAClickPicksARowAndClosesTheMenu() throws {
        let menu = try menu()
        var picks: [[Int]] = [], closes = 0
        menu.onPick = { picks.append($0) }
        menu.onClose = { closes += 1 }
        let level = try open(menu)
        let popup = level.popup.popupWindow
        XCTAssertTrue(LoomMenuPresenter.isShown)
        let point = try middle(of: 1, in: level)
        send(.leftMouseDown, point, in: popup)
        XCTAssertEqual(picks, [])
        send(.leftMouseUp, point, in: popup)
        XCTAssertEqual(picks, [[1]])
        XCTAssertTrue(menu.isClosed)
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(LoomMenuPresenter.isShown)
        try wait { !popup.isVisible }
    }

    func testTheArrowKeysMoveTheSelectionAndEnterPicksIt() throws {
        let menu = try menu()
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }
        let level = try open(menu)
        press(125)
        XCTAssertEqual(level.selected, 0)
        XCTAssertEqual(level.content.runtime.value(of: "selected"), .int(0))
        press(125)
        XCTAssertEqual(level.selected, 1)
        press(126)
        press(126)
        XCTAssertEqual(level.selected, 2)
        press(125)
        XCTAssertEqual(level.selected, 0)
        press(119)
        XCTAssertEqual(level.selected, 2)
        press(115)
        XCTAssertEqual(level.selected, 0)
        press(36)
        XCTAssertEqual(picks, [[0]])
        XCTAssertTrue(menu.isClosed)
    }

    func testTypingSelectsTheRowItStarts() throws {
        let level = try open(try menu())
        press(17, "t")
        XCTAssertEqual(level.selected, 2)
        try wait { level.selected == 2 }
        try pump(400)
        press(1, "s")
        XCTAssertEqual(level.selected, 1)
    }

    func testAShortcutPicksItsRow() throws {
        XCTAssertEqual(LoomMenuNavigation.returnKeyEquivalent(key: "\r", modifiers: [.command, .shift]), "Ctrl+Shift+Enter")
        let menu = try menu([LoomMenuEntry(title: "Copy", key: "Ctrl+C"), LoomMenuEntry(title: "Send", key: "Ctrl+Enter")])
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }
        _ = try open(menu)
        press(8, "c", .command)
        try wait { menu.isClosed }
        XCTAssertEqual(picks, [[0]])
        let second = try self.menu([LoomMenuEntry(title: "Copy", key: "Ctrl+C"), LoomMenuEntry(title: "Send", key: "Ctrl+Enter")])
        second.onPick = { picks.append($0) }
        _ = try open(second)
        press(36, "\r", .command)
        XCTAssertEqual(picks, [[0], [1]])
    }

    func testASubmenuOpensAndClosesFromTheKeyboard() throws {
        let menu = try menu(withSubmenu())
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }
        let level = try open(menu)
        press(125)
        press(124)
        XCTAssertEqual(menu.levels.count, 1)
        press(125)
        press(124)
        XCTAssertEqual(menu.levels.count, 2)
        XCTAssertEqual(menu.levels[1].selected, 0)
        XCTAssertEqual(menu.levels[1].frame.minY, level.frame.minY + 30)
        press(123)
        XCTAssertEqual(menu.levels.count, 1)
        XCTAssertEqual(level.selected, 1)
        press(124)
        press(53)
        XCTAssertEqual(menu.levels.count, 1)
        XCTAssertFalse(menu.isClosed)
        press(124)
        press(125)
        press(36)
        XCTAssertEqual(picks, [[1, 1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testEscapeClosesTheMenu() throws {
        let menu = try menu()
        _ = try open(menu)
        press(53)
        XCTAssertTrue(menu.isClosed)
    }

    func testTheSubmenuFollowsThePointer() throws {
        let menu = try menu(withSubmenu())
        let level = try open(menu)
        let popup = level.popup.popupWindow
        send(.mouseMoved, try middle(of: 1, in: level), in: popup)
        XCTAssertEqual(level.hovered, 1)
        XCTAssertEqual(level.content.runtime.value(of: "hovered"), .int(1))
        XCTAssertEqual(menu.levels.count, 1)
        try wait { menu.levels.count == 2 }
        let child = menu.levels[1]
        XCTAssertGreaterThan(child.frame.minX, level.frame.minX)
        send(.mouseMoved, try middle(of: 0, in: child), in: child.popup.popupWindow)
        try pump(300)
        XCTAssertEqual(menu.levels.count, 2)
        send(.mouseMoved, try middle(of: 2, in: level), in: popup)
        XCTAssertNil(level.hovered)
        try wait { menu.levels.count == 1 }
        XCTAssertNil(level.selected)
    }

    func testAClickOutsideClosesTheMenu() throws {
        let menu = try menu()
        _ = try open(menu)
        send(.leftMouseDown, CGPoint(x: 290, y: 190), in: window)
        XCTAssertFalse(menu.isClosed)
        send(.leftMouseUp, CGPoint(x: 290, y: 190), in: window)
        XCTAssertTrue(menu.isClosed)
        let second = try self.menu()
        _ = try open(second)
        send(.rightMouseDown, CGPoint(x: 290, y: 190), in: window)
        XCTAssertTrue(second.isClosed)
    }

    func testThePressOnTheTitleBarClosesTheMenu() throws {
        let menu = try menu()
        _ = try open(menu)
        _ = try window.native.send(Message.frameDown, 0, 0)
        XCTAssertTrue(menu.isClosed)
    }

    func testTheMenuClosesWithItsWindow() throws {
        let menu = try menu()
        let popup = try native(try open(menu))
        var ended = 0
        LoomHostWindow.lastWindowClosed = { ended += 1 }
        window.close()
        XCTAssertTrue(menu.isClosed)
        XCTAssertFalse(popup.native.isOpen)
        XCTAssertEqual(ended, 1)
    }

    func testAMenuIsNotCountedAmongTheWindows() throws {
        let count = LoomHostWindow.windows.count
        var ended = 0
        LoomHostWindow.lastWindowClosed = { ended += 1 }
        let menu = try menu()
        let popup = try native(try open(menu))
        XCTAssertEqual(LoomHostWindow.windows.count, count)
        menu.close()
        try wait { !popup.native.isOpen }
        XCTAssertEqual(ended, 0)
    }

    func testTheMenuStaysOnTheScreen() throws {
        let work = try XCTUnwrap(window.workArea?(window.frame.origin))
        XCTAssertGreaterThan(work.width, 400)
        let far = CGPoint(x: work.maxX - window.frame.minX - 10, y: work.maxY - window.frame.minY - 10)
        let content = window.convertPoint(toScreen: .zero)
        let point = CGPoint(x: far.x + window.frame.minX - content.x, y: far.y + window.frame.minY - content.y)
        let level = try open(try menu(), at: point)
        XCTAssertEqual(level.frame.maxX, work.maxX - 10, accuracy: 1)
        XCTAssertEqual(level.frame.maxY, work.maxY - 10, accuracy: 1)
    }

    func testAPressThatOpensTheMenuCanPickARow() throws {
        let menu = try menu()
        var picks: [[Int]] = []
        menu.onPick = { picks.append($0) }
        let libraries = LoomLibraries([LoomLibrary(name: "ui", summary: "Presentation", functions: [
            LoomFunction("menu", kind: .action, access: .app, summary: "Show the menu")
        ])])
        libraries.implementAction("ui.menu") { _, call in
            if let view = call.origin as? LoomView, let event = view.pressTapEvent { menu.show(event: event, from: view) }
        }
        let document = try LoomCompiler.compile("""
        import ui
        Rect().frame(width: 100, height: 30).id("opener").tapOnPress().onTap { ui.menu() }
        """, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
        window.contentView = view
        view.updateNow()
        let rect = view.rect(of: try XCTUnwrap(view.element(id: "opener")))
        send(.leftMouseDown, view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil), in: window)
        let level = try XCTUnwrap(menu.levels.first)
        let target = window.convertPoint(fromScreen: level.popup.popupWindow.convertPoint(toScreen: try middle(of: 1, in: level)))
        send(.leftMouseDragged, target, in: window)
        XCTAssertEqual(picks, [])
        send(.leftMouseUp, target, in: window)
        XCTAssertEqual(picks, [[1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testAMenuCanGrowWhileOpen() throws {
        let source = NSObject()
        let menu = try menu(withSubmenu())
        menu.rootSource = source
        let level = try open(menu)
        press(125)
        press(125)
        press(124)
        XCTAssertEqual(menu.levels.count, 2)
        menu.update(source: source, entries: [LoomMenuEntry(title: "Only")])
        XCTAssertEqual(menu.levels.count, 1)
        XCTAssertNil(level.selected)
        XCTAssertEqual(level.entries.count, 1)
    }
}
