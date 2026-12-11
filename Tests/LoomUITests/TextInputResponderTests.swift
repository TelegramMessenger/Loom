import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TextInputResponderTests: XCTestCase {
    func testFallbackTextFieldExposesItsDisabledStateToAppKit() throws {
        let doc = try LoomCompiler.compile("""
        state locked = true
        state name = ""
        VStack { TextField("Name", text: $name).disabled(locked).id("name") }
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: frame)
        window.contentView = view
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "name"))
        let field = try XCTUnwrap(view.textField(for: element))
        XCTAssertTrue(element.style.disabled)
        XCTAssertFalse(field.isEnabled)
        XCTAssertFalse(field.isAccessibilityEnabled())
        XCTAssertFalse(view.focusField(id: "name"))
        _ = window.makeFirstResponder(nil)

        view.runtime.set("locked", .bool(false))
        view.updateNow()
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(field.isAccessibilityEnabled())
        XCTAssertTrue(view.focusField(id: "name"))
        XCTAssertNotNil(field.currentEditor())

        view.runtime.set("locked", .bool(true))
        view.updateNow()
        XCTAssertFalse(field.isAccessibilityEnabled())
        XCTAssertNil(field.currentEditor())
    }

    func testFirstTextInputResponderIsTheFirstFieldInDocumentOrder() throws {
        let doc = try LoomCompiler.compile("""
        state a = ""
        state b = ""
        VStack { Text("x"); TextField("first", text: $a); TextField("second", text: $b) }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        let field = view.firstTextInputResponder() as? NSTextField
        XCTAssertNotNil(field)
        XCTAssertEqual(field?.placeholderAttributedString?.string, "first")
    }

    func testAutofocusAndTabSkipDisabledTextInputs() throws {
        let doc = try LoomCompiler.compile("""
        state locked = true
        state name = ""
        state email = ""
        VStack {
            Button("Before") {}.id("before")
            TextField("Name", text: $name).disabled(locked).id("name")
            TextField("Email", text: $email).id("email")
            Button("After") {}.id("after")
        }
        """)
        let frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: doc, frame: frame)
        window.contentView = view
        view.updateNow()
        let before = try XCTUnwrap(view.element(id: "before"))
        let after = try XCTUnwrap(view.element(id: "after"))
        let name = try XCTUnwrap(view.element(id: "name"))
        let email = try XCTUnwrap(view.element(id: "email"))
        let emailField = try XCTUnwrap(view.textField(for: email))
        XCTAssertTrue(view.firstTextInputResponder() === emailField)
        view.focus(before)
        view.moveFocus(forward: true)
        XCTAssertTrue(view.focused === email)
        XCTAssertNotNil(emailField.currentEditor())

        view.runtime.set("locked", .bool(false))
        view.updateNow()
        let nameField = try XCTUnwrap(view.textField(for: name))
        XCTAssertTrue(view.firstTextInputResponder() === nameField)
        view.focus(email)
        view.moveFocus(forward: false)
        XCTAssertTrue(view.focused === name)
        XCTAssertNotNil(nameField.currentEditor())

        view.runtime.set("locked", .bool(true))
        view.updateNow()
        view.focus(after)
        view.moveFocus(forward: false)
        XCTAssertTrue(view.focused === email)
    }

    func testScreensWithoutFieldsHaveNoTextInputResponder() throws {
        let doc = try LoomCompiler.compile("""
        state on = false
        VStack { Text("x"); Toggle(isOn: $on); Button("A") { on.toggle() } }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        XCTAssertNil(view.firstTextInputResponder())
    }

    func testHiddenFieldIsSkipped() throws {
        let doc = try LoomCompiler.compile("""
        state a = ""
        state b = ""
        state show = false
        VStack { if show { TextField("first", text: $a) }; TextField("second", text: $b) }
        """)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.updateNow()
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "second")
        view.runtime.set("show", .bool(true))
        view.updateNow()
        XCTAssertEqual((view.firstTextInputResponder() as? NSTextField)?.placeholderAttributedString?.string, "first")
    }
}
