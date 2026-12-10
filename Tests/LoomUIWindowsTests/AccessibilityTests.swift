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

    func testAClosedWindowAnswersNothing() throws {
        try open(Self.form)
        _ = try tree()
        window.close()
        try pump()
        XCTAssertEqual(try probe.read("Save"), "")
        XCTAssertEqual(try probe.act("Save", .press, 0, ""), Self.notAvailable)
    }
}
