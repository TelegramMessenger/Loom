import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class EditorMultilineHighlightTests: XCTestCase {
    func testEditingMultilineContentKeepsFullSourceHighlight() throws {
        let source = #"""
        VStack {
          Text("Prefix")
          /*
          Comment body
          */
          Text("""
          String body
          """)
          Text("Normal")
        }
        """#.replacingOccurrences(of: "\n", with: "\r\n")
        let suite = "EditorMultilineHighlightTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Multiline", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.compilesSource = false
        let editor = LoomEditorView(config)
        let storage = try XCTUnwrap(editor.codeView.textStorage)
        let palette = EditorPalette.current(dark: editor.codeView.isDarkAppearance)

        for (old, new, color) in [
            ("Prefix", String(repeating: "🌿", count: 40), palette.string),
            ("Comment body", "Text(123)", palette.comment),
            ("String body", "Text(456)", palette.string),
            ("Normal", "Control", palette.string),
        ] {
            let range = (editor.source as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound)
            editor.codeView.insertText(new, replacementRange: range)
            XCTAssertEqual(storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor, color, old)
            config.source = editor.source
            let fresh = LoomEditorView(config)
            XCTAssertEqual(storage, fresh.codeView.textStorage)
        }
    }
}
