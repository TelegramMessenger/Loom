import XCTest
import AppKit
@testable import LoomUI

private final class SecureLookalikeView: NSView {
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        .secureTextField
    }
}

final class LoomScreenReportTests: XCTestCase {
    private let secret = "CANARY-2FA-PW"

    private func makeRoot() -> NSView {
        NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    }

    private func label(_ text: String, y: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = NSRect(x: 10, y: y, width: 300, height: 20)
        return field
    }

    func testSecureTextFieldValueIsExcluded() {
        let root = makeRoot()
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        secure.stringValue = secret
        root.addSubview(secure)
        root.addSubview(label("Please create a password", y: 50))
        let texts = LoomScreenReport.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Please create a password"])
        XCTAssertFalse(texts.joined().contains(secret))
    }

    func testPlainTextFieldIsStillCollected() {
        let root = makeRoot()
        let plain = NSTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        plain.stringValue = "visible value"
        root.addSubview(plain)
        XCTAssertEqual(LoomScreenReport.visibleTexts(in: root), ["visible value"])
    }

    func testFieldEditorOfSecureFieldIsExcluded() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let root = makeRoot()
        window.contentView = root
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        root.addSubview(secure)
        root.addSubview(label("Enter a password", y: 50))
        XCTAssertTrue(window.makeFirstResponder(secure))
        let editor = window.fieldEditor(false, for: secure) as? NSTextView
        editor?.string = secret
        secure.stringValue = secret
        XCTAssertTrue(secure.currentEditor() != nil)
        let texts = LoomScreenReport.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Enter a password"])
        XCTAssertFalse(texts.joined().contains(secret))
    }

    func testDetachedFieldEditorWithSecureDelegateIsExcluded() {
        let root = makeRoot()
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        let editor = NSTextView(frame: NSRect(x: 10, y: 100, width: 300, height: 24))
        editor.isFieldEditor = true
        _ = editor.perform(NSSelectorFromString("setDelegate:"), with: secure)
        XCTAssertTrue(editor.delegate as? NSView === secure)
        editor.string = secret
        root.addSubview(editor)
        root.addSubview(label("Ordinary label", y: 50))
        let texts = LoomScreenReport.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Ordinary label"])
    }

    func testPlainTextViewIsStillCollected() {
        let root = makeRoot()
        let input = NSTextView(frame: NSRect(x: 10, y: 100, width: 300, height: 24))
        input.string = "typed message"
        root.addSubview(input)
        XCTAssertEqual(LoomScreenReport.visibleTexts(in: root), ["typed message"])
    }

    func testViewReportingSecureSubroleIsExcluded() {
        let root = makeRoot()
        let lookalike = SecureLookalikeView(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        let inner = label(secret, y: 0)
        lookalike.addSubview(inner)
        root.addSubview(lookalike)
        root.addSubview(label("Ordinary label", y: 50))
        XCTAssertEqual(LoomScreenReport.visibleTexts(in: root), ["Ordinary label"])
    }

    func testContainerMarkedSecureHidesItsPlainTextViewAndFieldButCanBeUnmarked() {
        let root = makeRoot()
        let container = NSView(frame: NSRect(x: 10, y: 10, width: 300, height: 60))
        let input = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.string = secret
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        field.stringValue = secret
        container.addSubview(input)
        container.addSubview(field)
        root.addSubview(container)
        root.addSubview(label("Ordinary label", y: 100))
        container.setAccessibilitySubrole(.secureTextField)
        XCTAssertEqual(LoomScreenReport.visibleTexts(in: root), ["Ordinary label"])
        container.setAccessibilitySubrole(nil)
        XCTAssertEqual(Set(LoomScreenReport.visibleTexts(in: root)), [secret, "Ordinary label"])
    }
}

final class AssistantContextResolverTests: XCTestCase {
    private final class Controller: NSViewController, AssistantContextProviding {
        var answers = true
        override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)) }
        func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? { answers ? AssistantContextResolverTests.target("controller", in: view) : nil }
    }

    private final class Attached: AssistantContextProviding {
        func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? { AssistantContextResolverTests.target("attached", in: nil) }
    }

    fileprivate static func target(_ id: String, in view: NSView?) -> AssistantDropTarget {
        AssistantDropTarget(id: id, zone: .window, chipLabel: id, title: id, highlightRectInWindow: NSRect(x: 5, y: 6, width: 7, height: 8), view: view, contextSummary: { nil })
    }

    func testViewsControllersAndWindowProvidersAnswerInOrder() throws {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 50, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = root
        let controller = Controller()
        root.addSubview(controller.view)
        let inside = NSPoint(x: 50, y: 50), outside = NSPoint(x: 300, y: 200)
        func found(_ point: NSPoint) -> AssistantDropTarget? { AssistantContextResolver.resolve(in: window, atWindowPoint: point) }

        let target = try XCTUnwrap(found(inside))
        XCTAssertEqual(target.id, "controller")
        XCTAssertTrue(target.view === controller.view)
        XCTAssertTrue(target.window === window)
        XCTAssertEqual(target.highlightRectInScreen, window.convertToScreen(target.highlightRectInWindow))
        XCTAssertNil(found(outside))

        let provider = Attached()
        root.assistantContextProvider = provider
        XCTAssertEqual(found(outside)?.id, "attached")
        XCTAssertEqual(found(inside)?.id, "controller")
        controller.answers = false
        XCTAssertEqual(found(inside)?.id, "attached")
        root.assistantContextProvider = nil

        let providers = AssistantContextResolver.windowProviders
        defer { AssistantContextResolver.windowProviders = providers }
        AssistantContextResolver.windowProviders = [{ _, _ in nil }, { found, point in found === window && point == outside ? Self.target("window", in: nil) : nil }]
        XCTAssertEqual(found(outside)?.id, "window")
        XCTAssertNil(found(inside))
    }
}
