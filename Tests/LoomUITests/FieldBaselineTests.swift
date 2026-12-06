import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class FieldBaselineTests: XCTestCase {
    private func make(size: Int, monospaced: Bool) throws -> (NSWindow, LoomView) {
        let mono = monospaced ? ".monospaced()" : ""
        let source = """
        state text = "typed"
        ZStack(alignment: .leading) {
            HStack(spacing: 8, alignment: .firstBaseline) {
                Text("Avery Chen ›").font(size: \(size), weight: .semibold)\(mono).id("prefix")
                TextField("Message", text: $text).font(size: \(size))\(mono).frame(height: \(size + 8)).fillWidth().id("field")
            }
        }.frame(width: 420, height: 40)
        """
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 420, height: 40))
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    func testFieldFollowsAFontChangeWithItsPlaceholderAndHeight() throws {
        let source = """
        state size = 11
        state text = ""
        HStack(spacing: 8, alignment: .firstBaseline) {
            Text("Name ›").font(size: size).id("prefix")
            TextField("Message", text: $text).font(size: size).frame(height: size + 8).fillWidth().id("field")
        }.frame(width: 420, height: 40)
        """
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 420, height: 40))
        window.contentView = view
        view.updateNow()
        for size in [18, 13] {
            view.publish("size", .int(size))
            view.updateNow()
            let prefix = try XCTUnwrap(view.element(id: "prefix"))
            let field = try XCTUnwrap(view.textField(for: try XCTUnwrap(view.element(id: "field"))))
            let placeholderFont = field.placeholderAttributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            XCTAssertEqual(placeholderFont?.pointSize, CGFloat(size), "the placeholder takes the new font")
            XCTAssertEqual(field.frame.height, ceil(field.intrinsicContentSize.height))
            let labelBaseline = view.absoluteFrame(prefix).minY + (view.textSystem.firstBaseline(prefix) ?? 0)
            XCTAssertEqual(labelBaseline, field.frame.minY + field.firstBaselineOffsetFromTop, accuracy: 0.75, "size \(size)")
        }
    }

    func testOneLineFieldSharesTheLabelsBaselineAtEverySize() throws {
        for monospaced in [false, true] {
            for size in 11...18 {
                let (_, view) = try make(size: size, monospaced: monospaced)
                let prefix = try XCTUnwrap(view.element(id: "prefix"))
                let fieldElement = try XCTUnwrap(view.element(id: "field"))
                let field = try XCTUnwrap(view.textField(for: fieldElement))
                let labelBaseline = view.absoluteFrame(prefix).minY + (view.textSystem.firstBaseline(prefix) ?? 0)
                let fieldBaseline = field.frame.minY + field.firstBaselineOffsetFromTop
                XCTAssertEqual(labelBaseline, fieldBaseline, accuracy: 0.75, "size \(size) monospaced \(monospaced)")
            }
        }
    }
}
