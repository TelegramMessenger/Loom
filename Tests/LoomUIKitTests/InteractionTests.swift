#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class InteractionTests: XCTestCase {
    private static let button = """
    state taps = 0
    VStack(spacing: 0) {
        Rect().frame(width: 120, height: 60).background("#000000").onTap { taps += 1 }.id("button")
    }
    """

    func testATapActivatesTheElementUnderIt() throws {
        let host = try LoomHost(Self.button)
        let button = try host.frame(of: "button")
        host.tap(at: CGPoint(x: button.midX, y: button.midY))
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
    }

    func testATapOutsideActivatesNothing() throws {
        let host = try LoomHost(Self.button)
        let button = try host.frame(of: "button")
        host.tap(at: CGPoint(x: button.midX, y: button.maxY + 40))
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testACancelledTouchDoesNotActivate() throws {
        let host = try LoomHost(Self.button)
        let button = try host.frame(of: "button")
        let p = CGPoint(x: button.midX, y: button.midY)
        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        host.view.cancelPointer(at: p)
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testScrollEventsMoveAScrollView() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) { Rect().frame(width: 300, height: 2000).background("#eeeeee") }
        }.id("scroll")
        """)
        let scroll = try XCTUnwrap(host.view.firstScroll())
        let p = CGPoint(x: 150, y: 200)
        host.view.scrollWheel(with: host.scroll(-40, phase: .began, at: p), at: p)
        host.view.scrollWheel(with: host.scroll(-80, phase: .changed, at: p), at: p)
        host.view.scrollWheel(with: host.scroll(0, phase: .ended, at: p), at: p)
        host.view.updateNow()
        XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
    }

    func testTextFieldsAreUIKitTextFields() throws {
        let host = try LoomHost("""
        state name = ""
        VStack { TextField("Name", text: $name).frame(width: 200, height: 30) }
        """)
        XCTAssertTrue(host.view.descendants.contains { $0 is UITextField })
    }

    func testAFocusedFieldKeepsFocusAndTextWhenItSwitchesBetweenOneAndSeveralLines() throws {
        let host = try LoomHost("""
        state lines = 1
        state name = ""
        VStack { TextField("Name", text: $name).lineLimit(lines).frame(width: 200).id("name") }
        """)
        host.window.makeKeyAndVisible()
        defer {
            host.window.endEditing(true)
            host.window.isHidden = true
        }
        let element = try XCTUnwrap(host.view.element(id: "name"))
        let field = try XCTUnwrap(host.view.textField(for: element) as? UITextField)
        XCTAssertTrue(field.becomeFirstResponder())
        field.text = "one two"
        host.view.fieldTextChanged(field)
        host.view.runtime.set("lines", .int(3))
        host.view.updateNow()
        let editor = try XCTUnwrap(host.view.textField(for: element) as? LoomMultilineEditor)
        XCTAssertNil(field.superview)
        XCTAssertTrue(editor.superview === host.view)
        XCTAssertTrue(editor.isFirstResponder)
        XCTAssertEqual(editor.text, "one two")
        editor.text = "three"
        host.view.textViewDidChange(editor)
        host.view.runtime.set("lines", .int(1))
        host.view.updateNow()
        let single = try XCTUnwrap(host.view.textField(for: element) as? UITextField)
        XCTAssertNil(editor.superview)
        XCTAssertTrue(single.isFirstResponder)
        XCTAssertEqual(single.text, "three")
        XCTAssertEqual(host.view.runtime.value(of: "name")?.asString, "three")
        XCTAssertTrue(single.resignFirstResponder())
        host.view.runtime.set("lines", .int(3))
        host.view.updateNow()
        let unfocused = try XCTUnwrap(host.view.textField(for: element) as? LoomMultilineEditor)
        XCTAssertFalse(unfocused.isFirstResponder)
        XCTAssertEqual(unfocused.text, "three")
    }
}

extension LoomHost {
    func event(_ type: LoomInputEvent.EventType, at p: CGPoint, clickCount: Int = 1) -> LoomInputEvent {
        LoomInputEvent(type: type, locationInWindow: view.convert(p, to: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, clickCount: clickCount)
    }

    func scroll(_ dy: CGFloat, phase: LoomInputEvent.Phase, at p: CGPoint) -> LoomInputEvent {
        LoomInputEvent(type: .scrollWheel, locationInWindow: view.convert(p, to: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: window, phase: phase, scrollingDeltaY: dy)
    }

    func tap(at p: CGPoint) {
        view.pointerDown(with: event(.leftMouseDown, at: p))
        view.pointerUp(with: event(.leftMouseUp, at: p))
        view.updateNow()
    }
}

extension UIView {
    var descendants: [UIView] { subviews + subviews.flatMap(\.descendants) }
}
#endif
