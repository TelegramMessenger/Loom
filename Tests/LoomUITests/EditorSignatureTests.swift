import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class EditorSignatureTests: XCTestCase {
    func testCaretSelectionReusesSignatureHelpAndManualRefreshStillResolves() throws {
        let source = #"VStack { Text("Example") }"#
        let config = try editorConfiguration("Example", source)
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let editor = LoomEditorView(config, frame: window.contentView!.bounds)
        window.contentView = editor
        defer {
            editor.codeView.hidePopovers()
            window.close()
        }
        let originalProvider = try XCTUnwrap(editor.codeView.signatureProvider)
        var providerCalls = 0
        editor.codeView.signatureProvider = { text, cursor in
            providerCalls += 1
            return originalProvider(text, cursor)
        }

        let cursor = NSMaxRange((source as NSString).range(of: "Text("))
        editor.select(NSRange(location: cursor, length: 0))
        let automaticHelp = try XCTUnwrap(editor.codeView.signaturePopover.currentHelp)
        XCTAssertEqual(providerCalls, 0)
        XCTAssertEqual(automaticHelp.name, "Text")
        XCTAssertEqual(automaticHelp.activeParameter, 0)

        editor.showSignatureHelp()
        XCTAssertEqual(providerCalls, 1)
        XCTAssertEqual(editor.codeView.signaturePopover.currentHelp, automaticHelp)

        editor.select(NSRange(location: 0, length: 0))
        XCTAssertNil(editor.codeView.signaturePopover.currentHelp)
        XCTAssertEqual(providerCalls, 1)
    }
}
