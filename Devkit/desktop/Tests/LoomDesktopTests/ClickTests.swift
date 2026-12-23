@testable import LoomDesktop
import LoomCompiler
import XCTest

final class ClickTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100), point = CGPoint(x: 100, y: 50), beside = CGPoint(x: 5, y: 5)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { [unowned self] name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func down(_ screen: Screen, _ p: CGPoint, clicks: Int = 1, modifiers: UInt32 = 0) { screen.down(p, button: 0, clicks: clicks, modifiers: modifiers) }
    private func up(_ screen: Screen, _ p: CGPoint, clicks: Int = 1, modifiers: UInt32 = 0) { screen.up(p, button: 0, clicks: clicks, modifiers: modifiers) }

    func testSegmentsDisabledDuringAPressKeepTheirSelection() throws {
        let screen = try open("""
        state locked = false
        state tab = 0
        Segments(titles: ["First", "Second"], binding: $tab).frame(width: 200, height: 100).disabled(locked).onChange { emit("tab", newValue) }
        """), second = CGPoint(x: 150, y: 50)
        down(screen, second)
        screen.change(0) { $0.set("locked", .bool(true)) }
        screen.frame(size, scale: 1, time: 1)
        up(screen, second)
        XCTAssertEqual(events, [])
        screen.change(0) { $0.set("locked", .bool(false)) }
        screen.frame(size, scale: 1, time: 2)
        down(screen, second)
        up(screen, second)
        XCTAssertEqual(events, ["tab 1"])
    }

    func testAClickOnSelectableTextDoesNotTapItsRow() throws {
        prepareDesktopText()
        for modifier in ["", ".tapOnPress()"] {
            let screen = try open("""
            HStack { Text("Readable text").selectable() }.frame(width: 200, height: 100).onTap { emit("tap") }.onLongPress { emit("hold") }\(modifier)
            """)
            XCTAssertNotNil(screen.hit(point) { $0.kind == .text })
            down(screen, point)
            up(screen, point)
            down(screen, point)
            screen.frame(size, scale: 1, time: 1)
            up(screen, point)
            XCTAssertEqual(events, [], modifier)
            down(screen, point)
            screen.move(beside, held: false)
            down(screen, beside)
            up(screen, beside)
            XCTAssertEqual(events, ["tap"], modifier)
        }
        let screen = try open("HStack { Text(\"Readable text\").selectable().onTap { emit(\"text\") } }.frame(width: 200, height: 100).onTap { emit(\"row\") }")
        down(screen, point)
        up(screen, point)
        XCTAssertEqual(events, ["text"])
    }

    func testADoubleClickThatSelectsTextIsNotADoubleTapOnItsRow() throws {
        for (at, modifiers, expected) in [(point, 0, []), (point, 1, []), (beside, 0, ["double"])] as [(CGPoint, UInt32, [String])] {
            let screen = try open("HStack { Text(\"Readable text\").selectable() }.frame(width: 200, height: 100).onDoubleTap { emit(\"double\") }")
            for clicks in 1...2 {
                down(screen, at, clicks: clicks, modifiers: clicks == 2 ? modifiers : 0)
                up(screen, at, clicks: clicks, modifiers: clicks == 2 ? modifiers : 0)
            }
            XCTAssertEqual(events, expected, "\(at) \(modifiers)")
        }
    }

    func testSelectingTextLeavesTheControlUnderItAlone() throws {
        for control in ["Slider(0, min: 0, max: 100)", "StepSlider(value: 0, steps: [[\"label\": \"S\"], [\"label\": \"M\"], [\"label\": \"L\"]])"] {
            for (text, changes) in [("Text(\"Readable text\").selectable()", false), ("Text(\"Readable text\")", true)] {
                let screen = try open("ZStack { \(control).frame(width: 200, height: 100).onChange { emit(\"change\") }\n\(text) }")
                let end = CGPoint(x: point.x + 30, y: point.y)
                down(screen, CGPoint(x: point.x + 10, y: point.y))
                screen.move(end, held: true)
                up(screen, end)
                screen.frame(size, scale: 1, time: screen.clock.now + 0.42)
                XCTAssertEqual(!events.isEmpty, changes, control + text)
            }
        }
    }

    func testAPickerUnderSelectableTextTakesThePress() throws {
        let text = "Text(\"Readable text\").selectable()"
        for cover in [text, "HStack { \(text) }.frame(width: 200, height: 100).onTap { emit(\"row\") }"] {
            let screen = try open("ZStack { ColorPicker(color: \"#ff0000\").frame(width: 200, height: 100).onChange { emit(\"color\") }\n\(cover) }")
            for clicks in 1...2 {
                events = []
                down(screen, point, clicks: clicks)
                screen.move(CGPoint(x: point.x + 30, y: point.y), held: true)
                up(screen, CGPoint(x: point.x + 30, y: point.y), clicks: clicks)
                XCTAssertEqual(Set(events), ["color"], cover)
                XCTAssertNil(screen.selectedText, cover)
            }
        }
    }

    func testAFieldUnderSelectableTextTakesThePress() throws {
        for (field, focused) in [("TextField(\"Name\")", true), ("SearchField(\"Find\")", true), ("SearchField(\"Find\").disabled(true)", false)] {
            let screen = try open("""
            ZStack {
                Rect().frame(width: 200, height: 100).onTap { emit("behind") }
                \(field).id("field").frame(width: 200, height: 100)
                Text("Readable text").selectable()
            }
            """)
            for clicks in 1...2 {
                down(screen, point, clicks: clicks)
                up(screen, point, clicks: clicks)
            }
            XCTAssertEqual(screen.painter.field?.element?.style.id == "field", focused, field)
            XCTAssertNil(screen.selectedText, field)
            XCTAssertEqual(events, [], field)
        }
    }

    func testAnInterruptedSelectionDoesNotStopTheNextDoubleTap() throws {
        let screen = try open("HStack { Text(\"Readable text\").selectable() }.frame(width: 200, height: 100).onDoubleTap { emit(\"double\") }")
        down(screen, point)
        up(screen, point)
        down(screen, point, modifiers: 1)
        screen.settlePress()
        down(screen, beside, clicks: 2)
        up(screen, beside, clicks: 2)
        XCTAssertEqual(events, ["double"])
    }
}
