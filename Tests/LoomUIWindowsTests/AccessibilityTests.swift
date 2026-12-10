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

final class AccessibilityTests: PixelTestCase {
    private static let down: UInt16 = 125
    private static let notAvailable = Int32(bitPattern: 0x80040201)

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

    private func open(_ source: String, width: CGFloat = 300, height: CGFloat = 300) throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: width, height: height), thread: Self.thread)
        let document = try LoomCompiler.compile(source, trust: .app)
        view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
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

    private func wait(_ done: () throws -> Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        for _ in 0..<100 {
            if try done() { return }
            try pump(20)
        }
        XCTFail("timed out", file: file, line: line)
    }

    private func fresh() throws { try pump(300) }

    private func tree() throws -> [String] {
        try fresh()
        return try probe.tree().split(separator: "\n").map(String.init)
    }

    private func read(_ name: String) throws -> String {
        try probe.read(name)
    }

    private func words(_ name: String) throws -> Set<String> {
        Set(try read(name).split(separator: " ").map(String.init))
    }

    @discardableResult
    private func act(_ name: String, _ action: AccessibleAction, _ number: Double = 0, _ text: String = "") throws -> Int32 {
        let result = try probe.act(name, action, number, text)
        try pump()
        return result
    }

    private func events(_ change: () throws -> Void) throws -> [String] {
        try pump()
        _ = try probe.events()
        try change()
        try pump(200)
        return try probe.events().split(separator: "\n").map(String.init)
    }

    private func slot(_ name: String) -> Value { view.runtime.value(of: name) ?? .null }

    private static let form = """
    state alerts = false
    state volume = 40.0
    state name = "Ann"
    state secret = "hush"
    state count = 0
    VStack(spacing: 8) {
        Text("Settings")
        Toggle(isOn: $alerts).accessibilityLabel("Alerts").id("alerts")
        Slider(value: $volume, min: 0, max: 100).accessibilityLabel("Volume")
        TextField("Your name", text: $name).accessibilityLabel("Name").frame(height: 24)
        TextField("Password", text: $secret).secure().accessibilityLabel("Password").frame(height: 24)
        Button { Text("Save") }.onTap { count = count + 1 }
        Button { Text("Locked") }.onTap { count = count + 10 }.disabled(true)
        Progress(0.5).accessibilityLabel("Upload").frame(height: 4)
        Rect().frame(width: 10, height: 10).accessibility("Hidden", role: "none")
    }.fillWidth()
    """

    func testAFormIsATreeOfControls() throws {
        try open(Self.form)
        XCTAssertEqual(try tree(), [
            "text Settings", "checkBox Alerts", "slider Volume", "edit Name", "edit Password", "button Save", "button Locked", "progress Upload",
        ])
    }

    func testEachControlSaysWhatItIs() throws {
        try open(Self.form)
        XCTAssertTrue(try read("Alerts").hasPrefix("checkBox focusable off id=alerts at="))
        XCTAssertTrue(try read("Volume").hasPrefix("slider focusable number=4000/0-10000 "))
        XCTAssertTrue(try read("Name").hasPrefix("edit focusable edit=Ann "))
        XCTAssertTrue(try read("Password").hasPrefix("edit focusable password edit= "))
        XCTAssertTrue(try read("Save").hasPrefix("button focusable invoke "))
        XCTAssertTrue(try words("Locked").isSuperset(of: ["button", "disabled"]))
        XCTAssertTrue(try read("Upload").hasPrefix("progress number=50/0-100 "))
    }

    func testFramesAreThePixelsOnTheScreen() throws {
        try open("ZStack { Button { Text(\"Go\") }.frame(width: 80, height: 40).onTap { emit(\"go\") } }.fillWidth().fillHeight()")
        let scale = window.backingScaleFactor
        let button = try XCTUnwrap(view.focusables().first)
        let frame = view.rect(of: button)
        let words = try words("Go")
        let expected = [frame.minX, frame.minY, frame.width, frame.height].map { Int(($0 * scale).rounded()) }
        XCTAssertEqual(words.first { $0.hasPrefix("at=") }, "at=" + expected.map(String.init).joined(separator: ","))
    }

    func testPressingAButtonRunsIt() throws {
        try open(Self.form)
        XCTAssertEqual(try act("Save", .press), 0)
        try wait { slot("count").asInt == 1 }
        XCTAssertFalse(try words("Locked").contains("invoke"))
        XCTAssertNotEqual(try act("Locked", .press), 0)
        XCTAssertEqual(slot("count").asInt, 1)
    }

    func testTogglingChangesAndReports() throws {
        try open(Self.form)
        let events = try events { XCTAssertEqual(try act("Alerts", .press), 0) }
        XCTAssertTrue(slot("alerts").isTruthy)
        XCTAssertTrue(try words("Alerts").contains("on"))
        XCTAssertTrue(events.contains("toggle Alerts 1"), "\(events)")
    }

    func testASliderTakesANumberInItsRange() throws {
        try open(Self.form)
        XCTAssertEqual(try act("Volume", .setNumber, 75), 0)
        XCTAssertEqual(slot("volume").asDouble, 75)
        XCTAssertEqual(try act("Volume", .setNumber, 500), 0)
        XCTAssertEqual(slot("volume").asDouble, 100)
        XCTAssertNotEqual(try act("Upload", .setNumber, 1), 0)
    }

    func testAFieldTakesText() throws {
        try open(Self.form)
        let events = try events { XCTAssertEqual(try act("Name", .setText, 0, "Beatrice"), 0) }
        XCTAssertEqual(slot("name").asString, "Beatrice")
        XCTAssertTrue(try words("Name").contains("edit=Beatrice"))
        XCTAssertTrue(events.contains("text Name Beatrice"), "\(events)")
        XCTAssertEqual(try act("Name", .setText, 0, ""), 0)
        XCTAssertEqual(slot("name").asString, "")
    }

    func testASecretNeverLeavesItsField() throws {
        try open(Self.form)
        XCTAssertFalse(try read("Password").contains("hush"))
        XCTAssertEqual(try act("Password", .setText, 0, "new"), 0)
        XCTAssertEqual(slot("secret").asString, "new")
    }

    func testFocusMovesTheKeyboard() throws {
        try open(Self.form)
        window.isKeyWindow = true
        XCTAssertEqual(try act("Save", .focus), 0)
        XCTAssertTrue(try words("Save").contains("focused"))
        XCTAssertEqual(try act("Name", .focus), 0)
        XCTAssertTrue(window.firstResponder is LoomFieldView)
        XCTAssertTrue(try words("Name").contains("focused"))
        XCTAssertFalse(try words("Save").contains("focused"))
    }

    func testThePagesFocusReachesTheReader() throws {
        try open(Self.form)
        window.isKeyWindow = true
        _ = try tree()
        let events = try events { view.moveFocus(forward: true) }
        XCTAssertTrue(events.contains("focus Alerts"), "\(events)")
    }

    func testSegmentsAreRadioButtons() throws {
        try open("""
        state tab = 0
        VStack { Segments(titles: ["All", "Missed", "Sent"], binding: $tab).accessibilityLabel("Filter").fillWidth() }.fillWidth()
        """)
        XCTAssertEqual(try tree(), ["group Filter", "  radioButton All", "  radioButton Missed", "  radioButton Sent"])
        XCTAssertTrue(try words("All").contains("selected"))
        XCTAssertEqual(try act("Sent", .select), 0)
        XCTAssertEqual(slot("tab").asInt, 2)
        try fresh()
        XCTAssertTrue(try words("Sent").contains("selected"))
        XCTAssertTrue(try words("All").contains("unselected"))
    }

    func testLinksAreChildrenOfTheirText() throws {
        try open("""
        state opened = ""
        VStack { Text("Read the [terms](https://a.example) and the [rules](https://b.example)").markdown().onLink { opened = url } }.fillWidth()
        """)
        let first = try tree()
        XCTAssertTrue(first.contains("  link terms"), "\(first)")
        XCTAssertTrue(first.contains("  link rules"), "\(first)")
        XCTAssertEqual(try tree(), first)
    }

    func testNamedActionsAreButtonsInTheElement() throws {
        try open("""
        state last = -1
        VStack { Text("Message").onTap { last = 100 }.accessibilityAction(["Reply", "Forward"]) { last = action } }.fillWidth()
        """)
        XCTAssertEqual(try tree(), ["button Message", "  button Reply", "  button Forward"])
        XCTAssertEqual(try act("Forward", .press), 0)
        try wait { slot("last").asInt == 1 }
    }

    func testShowMenuRunsTheMenu() throws {
        try open("""
        state shown = 0
        VStack { Button { Text("More") }.onTap { emit("more") }.onMenu { shown = shown + 1 }; Button { Text("Plain") }.onTap { emit("plain") } }.fillWidth()
        """)
        XCTAssertEqual(try act("More", .showMenu), 0)
        try wait { slot("shown").asInt == 1 }
        XCTAssertNotEqual(try act("Plain", .showMenu), 0)
    }

    private static let list = """
    ScrollView {
        List(spacing: 0) {
            for i in range(30) key i { Button { Text("Row \\(i)") }.onTap { emit("row") }.frame(height: 40).fillWidth() }
        }
    }.fillWidth().fillHeight().id("list")
    """

    private func openList() throws -> Element {
        try open(Self.list, height: 200)
        func find(_ element: Element) -> Element? { element.kind == .scroll ? element : element.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(view.runtime.root))
    }

    func testAListScrolls() throws {
        let scroll = try openList()
        let lines = try tree()
        XCTAssertEqual(lines.first, "pane ")
        XCTAssertTrue(lines.contains("  button Row 0"), "\(lines)")
        XCTAssertEqual(try act("", .scrollPages, 1), 0)
        try wait { scroll.scrollOffset.y > 100 }
        XCTAssertEqual(try act("", .scrollTo, 1), 0)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 1)
        XCTAssertTrue(try words("").contains { $0.hasPrefix("scroll=100/") })
        XCTAssertEqual(try act("", .scrollTo, 0), 0)
        XCTAssertEqual(scroll.scrollOffset.y, 0, accuracy: 1)
    }

    func testAReaderGoesThroughALongListRowByRow() throws {
        _ = try openList()
        var read: [String] = []
        while let next = try tree().dropFirst().map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !read.contains($0) }) {
            read.append(next)
            XCTAssertEqual(try act(String(next.dropFirst("button ".count)), .reveal), 0)
            guard read.count <= 30 else { break }
        }
        XCTAssertEqual(read, (0..<30).map { "button Row \($0)" })
    }

    func testARowOutOfSightIsOffscreen() throws {
        _ = try openList()
        let last = try XCTUnwrap(try tree().last).trimmingCharacters(in: .whitespaces).dropFirst("button ".count)
        XCTAssertTrue(try words(String(last)).contains("offscreen"))
        XCTAssertFalse(try words("Row 0").contains("offscreen"))
    }

    func testThePointUnderAFingerIsFound() throws {
        try open(Self.list, height: 200)
        _ = try tree()
        let point = window.convertPoint(toScreen: CGPoint(x: 150, y: 60))
        let node = try XCTUnwrap(view.accessibleNode(at: point))
        XCTAssertEqual(node.accessibleState?.label, "Row 1")
        XCTAssertNil(view.accessibleNode(at: window.convertPoint(toScreen: CGPoint(x: 150, y: 900))))
    }

    func testNewElementsAreReported() throws {
        try open("""
        state more = false
        VStack { Text("One"); if more { Text("Two") } }.fillWidth()
        """)
        XCTAssertEqual(try tree(), ["text One"])
        let events = try events {
            view.runtime.set("more", .bool(true))
            view.updateNow()
        }
        XCTAssertTrue(events.contains("structure"), "\(events)")
        XCTAssertEqual(try tree(), ["text One", "text Two"])
    }

    func testElementsKeepTheirIdentity() throws {
        try open(Self.form)
        _ = try tree()
        let before = view.accessibleNodes.map { $0.accessibleID }
        view.runtime.set("alerts", .bool(true))
        view.updateNow()
        XCTAssertEqual(view.accessibleNodes.map { $0.accessibleID }, before)
    }

    private func text(_ name: String, _ query: AccessibleTextQuery, _ move: Int32 = 0, from find: String = "") throws -> String {
        try probe.text(name, query, move, find)
    }

    private func focusField(_ name: String) throws -> LoomFieldView {
        window.isKeyWindow = true
        XCTAssertEqual(try act(name, .focus), 0)
        return try XCTUnwrap(window.firstResponder as? LoomFieldView)
    }

    func testAReaderGoesThroughAFieldsText() throws {
        try open(Self.form)
        view.runtime.set("name", .string("Ann Lee, 3"))
        view.updateNow()
        try fresh()
        XCTAssertEqual(try text("Name", .character, from: "A"), "0:A")
        XCTAssertEqual(try text("Name", .character, 4, from: "A"), "4:L")
        XCTAssertEqual(try text("Name", .character, 50, from: "A"), "9:3")
        XCTAssertEqual(try text("Name", .character, -1, from: "L"), "-1: ")
        XCTAssertEqual(try text("Name", .word, from: "nn"), "0:Ann ")
        XCTAssertEqual(try text("Name", .word, 1, from: "nn"), "1:Lee")
        XCTAssertEqual(try text("Name", .word, 9, from: "nn"), "3:3")
        XCTAssertEqual(try text("Name", .word, -1, from: "Lee"), "-1:Ann ")
        XCTAssertEqual(try text("Name", .line, from: "Lee"), "0:Ann Lee, 3")
        XCTAssertEqual(try text("Name", .character, from: "Zed"), "not found")
    }

    func testAReaderFollowsAndMovesTheCaret() throws {
        try open(Self.form)
        let field = try focusField("Name")
        XCTAssertEqual(try text("Name", .selection), "Ann")
        XCTAssertEqual(try text("Name", .select, from: "nn"), "")
        XCTAssertEqual(field.editor.selection, NSRange(location: 1, length: 2))
        XCTAssertEqual(try text("Name", .selection), "nn")
        field.selectInput(NSRange(location: 1, length: 0))
        XCTAssertEqual(try text("Name", .character), "0:n")
    }

    func testTypingAndCaretMovesAreReported() throws {
        try open(Self.form)
        let field = try focusField("Name")
        _ = try tree()
        let moves = try events { field.selectInput(NSRange(location: 0, length: 0)) }
        XCTAssertTrue(moves.contains("caret Name"), "\(moves)")
        XCTAssertFalse(moves.contains("typed Name"), "\(moves)")
        let typing = try events { field.insert("J") }
        XCTAssertTrue(typing.contains("typed Name"), "\(typing)")
        XCTAssertTrue(typing.contains("caret Name"), "\(typing)")
        XCTAssertEqual(try text("Name", .line), "0:JAnn")
    }

    func testAFieldsLinesAndParagraphs() throws {
        try open("""
        state draft = "one two three four five"
        VStack { TextField("", text: $draft).lineLimit(4).accessibilityLabel("Note").frame(width: 80) }
        """)
        view.runtime.set("draft", .string("one two three four\n\nlast"))
        view.updateNow()
        try fresh()
        let lines = try (0..<3).map { try text("Note", .line, Int32($0), from: "one") }
        XCTAssertTrue(lines[0].hasPrefix("0:one"), "\(lines)")
        XCTAssertTrue(lines[1].hasPrefix("1:"), "\(lines)")
        XCTAssertNotEqual(lines[0].dropFirst(2), lines[1].dropFirst(2))
        XCTAssertEqual(try text("Note", .paragraph, from: "two"), "0:one two three four\n")
        XCTAssertEqual(try text("Note", .paragraph, 1, from: "two"), "1:\n")
        XCTAssertEqual(try text("Note", .paragraph, 5, from: "two"), "2:last")
        XCTAssertEqual(try text("Note", .paragraph, -2, from: "last"), "-2:one two three four\n")
    }

    func testAnEmptyLastLineIsALine() throws {
        try open("""
        state draft = "x"
        VStack { TextField("", text: $draft).lineLimit(4).accessibilityLabel("Note").frame(width: 200) }
        """)
        view.runtime.set("draft", .string("one\n"))
        view.updateNow()
        try fresh()
        XCTAssertEqual(try text("Note", .line, 1, from: "one"), "1:")
        XCTAssertEqual(try text("Note", .line, 2, from: "one"), "1:")
    }

    func testTheFrameOfTextIsWhereItIsDrawn() throws {
        try open(Self.form)
        let words = try words("Name")
        let field = try XCTUnwrap(words.first { $0.hasPrefix("at=") }?.dropFirst(3).split(separator: ",").compactMap { Int($0) })
        func frame(_ part: String) throws -> [Int] {
            let rects = try text("Name", .part, from: part).split(separator: ";")
            XCTAssertEqual(rects.count, 1)
            return rects.first.map { $0.split(separator: ",").compactMap { Int($0) } } ?? []
        }
        let whole = try frame("Ann"), start = try frame("A"), end = try frame("nn")
        XCTAssertEqual(start[0], whole[0])
        XCTAssertEqual(start[0] + start[2], end[0], accuracy: 1)
        XCTAssertEqual(end[0] + end[2], whole[0] + whole[2], accuracy: 1)
        XCTAssertGreaterThanOrEqual(whole[1], field[1] - 1)
        XCTAssertLessThanOrEqual(whole[1] + whole[3], field[1] + field[3] + 1)
    }

    func testOnlyAReadableFieldHasText() throws {
        try open(Self.form)
        XCTAssertEqual(try text("Password", .line), "none")
        XCTAssertEqual(try text("Save", .line), "none")
        XCTAssertEqual(try text("Name", .line, from: "Ann"), "0:Ann")
    }

    private func press(_ keyCode: UInt16) {
        window.sendEvent(LoomInputEvent(type: .keyDown, locationInWindow: .zero, timestamp: ProcessInfo.processInfo.systemUptime, window: window, modifierFlags: [], keyCode: keyCode, characters: "", charactersIgnoringModifiers: ""))
    }

    func testAMenuSaysWhereItIs() throws {
        try open(Self.form)
        let page = try LoomCompiler.compile("""
        state items = []
        state selected = -1
        VStack {
            HStack { Text("Copy") }.frame(width: 120, height: 30).id("menu.0").onTap { emit("menuPick", 0) }
            HStack { Text("Paste") }.frame(width: 120, height: 30).id("menu.1").onTap { emit("menuPick", 1) }
        }
        """)
        let menu = LoomMenuPresenter(entries: [LoomMenuEntry(title: "Copy"), LoomMenuEntry(title: "Paste")], style: .init(backdrop: .veil, dark: false, fill: red)) { _ in LoomView(document: page) }
        var picked: [Int] = []
        menu.onPick = { picked = $0 }
        menu.show(event: LoomInputEvent(type: .rightMouseDown, locationInWindow: CGPoint(x: 40, y: 40), timestamp: ProcessInfo.processInfo.systemUptime, window: window), from: view)
        defer { menu.close() }
        let popup = try XCTUnwrap(menu.levels.first?.popup.popupWindow as? LoomHostWindow)
        try pump()
        try probe.close()
        probe = AccessibilityProbe(popup.native)
        XCTAssertEqual(try tree(), ["menuItem Copy", "menuItem Paste"])
        XCTAssertFalse(try words("Copy").contains("focused"))
        let first = try events { press(Self.down) }
        XCTAssertTrue(first.contains("focus Copy"), "\(first)")
        XCTAssertTrue(try words("Copy").contains("focused"))
        let second = try events { press(Self.down) }
        XCTAssertTrue(second.contains("focus Paste"), "\(second)")
        XCTAssertFalse(try words("Copy").contains("focused"))
        XCTAssertEqual(try act("Paste", .press), 0)
        try wait { picked == [1] }
    }

    func testAClosingMenuSaysSoAndGivesFocusBack() throws {
        try open(Self.form)
        window.isKeyWindow = true
        _ = try tree()
        view.moveFocus(forward: true)
        let page = try LoomCompiler.compile("state items = []\nVStack { Rect().frame(width: 120, height: 30).id(\"menu.0\").onTap { emit(\"menuPick\", 0) } }")
        let menu = LoomMenuPresenter(entries: [LoomMenuEntry(title: "Copy")], style: .init(backdrop: .veil, dark: false, fill: red)) { _ in LoomView(document: page) }
        menu.show(event: LoomInputEvent(type: .rightMouseDown, locationInWindow: CGPoint(x: 40, y: 40), timestamp: ProcessInfo.processInfo.systemUptime, window: window), from: view)
        let popup = try XCTUnwrap(menu.levels.first?.popup.popupWindow as? LoomHostWindow)
        try pump()
        let inside = AccessibilityProbe(popup.native)
        _ = try inside.tree()
        let closing = try events { menu.close() }
        XCTAssertTrue(closing.contains("focus Alerts"), "\(closing)")
        XCTAssertTrue(try inside.events().contains("menu closed"))
        try inside.close()
    }

    func testAClosedWindowAnswersNothing() throws {
        try open(Self.form)
        _ = try tree()
        window.close()
        try pump()
        XCTAssertEqual(try probe.read("Save"), "")
        XCTAssertEqual(try probe.act("Save", .press, 0, ""), Self.notAvailable)
    }
}
