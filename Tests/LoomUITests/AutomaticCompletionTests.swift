import AppKit
import LoomCompiler
import XCTest
@testable import LoomTools

final class AutomaticCompletionTests: XCTestCase {
    private func withEditor(_ run: (LoomCodeEditorView, LoomCodeTextView) throws -> Void) throws {
        let frame = NSRect(x: 0, y: 0, width: 650, height: 480)
        let editor = LoomCodeEditorView(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { window.close() }
        let view = try XCTUnwrap(editor.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? LoomCodeTextView }.first)
        defer { view.hidePopovers() }
        try run(editor, view)
    }

    func testHiddenMenuSkipsProviderButStillRefreshesSignatureHelp() throws {
        try withEditor { editor, view in
            var requests = 0
            var signatures = 0
            view.completionProvider = { _, cursor in
                requests += 1
                return (NSRange(location: cursor, length: 0), [])
            }
            view.signatureProvider = { _, _ in
                signatures += 1
                return nil
            }
            for text in ["", "Text(", "Text(\"x\")", "Text(x, ", "a:", "a\n", "a\r\n", "a+", "a[", "🙌"] {
                editor.setText(text, language: .loom)
                view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
                let before = (requests, signatures)
                view.refreshCompletion(force: false)
                XCTAssertEqual(requests, before.0, text)
                XCTAssertEqual(signatures, before.1 + 1, text)
                let prior = requests
                view.refreshCompletion(force: true)
                XCTAssertEqual(requests, prior + 1, text)
            }
        }
    }

    func testAutomaticTriggersAndJSONKeysKeepTheirProvider() throws {
        try withEditor { editor, view in
            var requests = 0
            view.completionProvider = { _, cursor in
                requests += 1
                return (NSRange(location: cursor, length: 0), [])
            }
            for text in ["Tr", "id_", "v2", "имя", "文字", "e\u{301}", "row.", "$", "Image(\"", "Image(\"a."] {
                editor.setText(text, language: .loom)
                view.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
                let before = requests
                view.refreshCompletion(force: false)
                XCTAssertEqual(requests, before + 1, text)
            }
            let key = "{\"font "
            for language in [LoomCodeEditorView.Language.json, .loom, .json] {
                editor.setText(key, language: language)
                view.setSelectedRange(NSRange(location: key.utf16.count, length: 0))
                let before = requests
                view.refreshCompletion(force: false)
                XCTAssertEqual(requests, before + (language == .json ? 1 : 0))
            }
        }
    }

    func testOpeningCallDismissesSuggestionsAndShowsParameters() throws {
        try withEditor { editor, view in
            editor.setText("Te", language: .loom)
            view.setSelectedRange(NSRange(location: 2, length: 0))
            view.refreshCompletion(force: false)
            XCTAssertTrue(view.popup.items.contains { $0.label == "Text" })
            XCTAssertTrue(view.popup.isVisible)
            view.insertText("xt", replacementRange: NSRange(location: NSNotFound, length: 0))
            view.insertText("(", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(editor.text, "Text()")
            XCTAssertFalse(view.popup.isVisible)
            XCTAssertEqual(view.signaturePopover.currentHelp?.name, "Text")
            view.refreshCompletion(force: true)
            XCTAssertTrue(view.popup.isVisible)
        }
    }
}
