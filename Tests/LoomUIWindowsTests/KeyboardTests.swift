import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class KeyboardTests: PixelTestCase {
    private enum Code {
        static let tab: UInt16 = 48
        static let space: UInt16 = 49
        static let escape: UInt16 = 53
        static let home: UInt16 = 115
        static let pageUp: UInt16 = 116
        static let end: UInt16 = 119
        static let pageDown: UInt16 = 121
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    private var window: LoomHostWindow!
    private var view: LoomView!
    private var probe: AccessibilityProbe!

    override func tearDown() {
        try? probe?.close()
        probe = nil
        window?.close()
        window = nil
        view = nil
        super.tearDown()
    }

    private static let tasks = """
    state tasks = map(range(100), i => ["id": i + 1, "done": false])
    func add() { tasks = [["id": 1000, "done": false]] + tasks }
    func toggle(id) { let i = findIndex(tasks, t => t.id == id); tasks[i].done.toggle() }
    VStack(spacing: 0) {
        Button("Add") { add() }.frame(height: 40).id("add")
        ScrollView {
            List(spacing: 0) {
                for t in tasks key t.id {
                    HStack { Text("\\(t.id)"); Spacer(); Toggle(value: t.done).onTap { toggle(t.id) }.accessibilityLabel("Task \\(t.id)").id("task-\\(t.id)") }
                        .frame(height: 50).fillWidth()
                }
            }
        }.grow().id("list")
    }
    """

    private func open(_ source: String = tasks) throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 240), thread: Self.thread)
        view = LoomView(document: try LoomCompiler.compile(source, trust: .app), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        try window.show(activate: false)
        view.updateNow()
        probe = AccessibilityProbe(window.native)
        try pump()
    }

    private func pump(_ milliseconds: Int32 = 60) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func press(_ code: UInt16, _ times: Int = 1, _ modifiers: LoomInputEvent.ModifierFlags = []) {
        for _ in 0..<times {
            window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: code))
            view.updateNow()
        }
    }

    private var focused: String? { view.focused?.style.id }
    private var scroll: Element { get throws { try XCTUnwrap(view.element(id: "list")) } }

    private func rows() throws -> [String] {
        try pump(300)
        return try probe.tree().split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("checkBox") }.map { String($0.dropFirst(9)) }
    }

    func testANewRowIsReadWhereItIs() throws {
        try open()
        let before = try rows()
        XCTAssertEqual(Array(before.prefix(3)), ["Task 1", "Task 2", "Task 3"])
        press(Code.tab)
        press(Code.space)
        XCTAssertEqual(Array(try rows().prefix(3)), ["Task 1000", "Task 1", "Task 2"])
        press(Code.tab)
        XCTAssertEqual(focused, "task-1000")
        press(Code.tab)
        XCTAssertEqual(focused, "task-1")
        press(Code.tab, 1, .shift)
        XCTAssertEqual(focused, "task-1000")
    }

    func testATickedRowStaysWhereItIs() throws {
        try open()
        press(Code.tab, 3)
        XCTAssertEqual(focused, "task-2")
        press(Code.space)
        XCTAssertEqual(Array(try rows().prefix(4)), ["Task 1", "Task 2", "Task 3", "Task 4"])
        press(Code.tab)
        XCTAssertEqual(focused, "task-3")
    }

    func testRowsScrolledBackToAreReadInOrder() throws {
        try open()
        press(Code.end)
        try pump(500)
        press(Code.home)
        try pump(500)
        let numbers = try rows().compactMap { Int($0.dropFirst(5)) }
        XCTAssertEqual(numbers, numbers.sorted())
        XCTAssertEqual(numbers.first, 1)
    }

    func testTheListScrollsWhileAControlHasTheFocus() throws {
        try open()
        press(Code.tab, 2)
        XCTAssertEqual(focused, "task-1")
        for (code, moves) in [(Code.pageDown, 176), (Code.down, 216), (Code.up, 176), (Code.pageUp, 0)] as [(UInt16, CGFloat)] {
            press(code)
            try pump(450)
            XCTAssertEqual(try scroll.scrollOffset.y, moves, accuracy: 1)
            XCTAssertEqual(focused, "task-1")
        }
        press(Code.end)
        try pump(450)
        XCTAssertEqual(try scroll.scrollOffset.y, 4800, accuracy: 1)
        press(Code.escape)
        press(Code.home)
        try pump(450)
        XCTAssertEqual(try scroll.scrollOffset.y, 0, accuracy: 1)
    }

    func testTheArrowsMoveASlider() throws {
        try open("""
        state volume = 40.0
        ScrollView {
            Slider(value: $volume, min: 0, max: 100).frame(height: 30).fillWidth().id("slider")
            Rect().frame(height: 900)
        }.id("list")
        """)
        press(Code.tab)
        XCTAssertEqual(focused, "slider")
        XCTAssertEqual(view.focusRing.frame.minX, 0, accuracy: 0.01)
        XCTAssertEqual(view.focusRing.frame.maxX, 300, accuracy: 0.01)
        press(Code.up)
        let raised = try XCTUnwrap(view.runtime.value(of: "volume")?.asDouble)
        XCTAssertGreaterThan(raised, 40)
        press(Code.down)
        XCTAssertEqual(view.runtime.value(of: "volume")?.asDouble ?? 0, 40, accuracy: 0.01)
        XCTAssertEqual(try scroll.scrollOffset.y, 0)
    }

    func testTheFocusRingStaysOnItsControl() throws {
        try open()
        press(Code.tab)
        XCTAssertTrue(view.focusRing.superlayer === view.content)
        press(Code.tab)
        let list = try XCTUnwrap(try scroll.renderObject as? ScrollLayer)
        XCTAssertTrue(view.focusRing.superlayer === list.content)
        let first = view.focusRing.frame
        press(Code.pageDown)
        try pump(450)
        XCTAssertEqual(view.focusRing.frame, first)
        press(Code.pageUp)
        try pump(450)
        view.runtime.set("tasks", .list([.record(["id": .int(500), "done": .bool(false)])] + (view.runtime.value(of: "tasks")?.asList ?? [])))
        view.updateNow()
        XCTAssertEqual(focused, "task-1")
        XCTAssertEqual(view.focusRing.frame.minY, first.minY + 50, accuracy: 0.5)
        press(Code.tab, 1, .shift)
        press(Code.tab, 1, .shift)
        XCTAssertEqual(focused, "add")
        XCTAssertTrue(view.focusRing.superlayer === view.content)
    }
}
