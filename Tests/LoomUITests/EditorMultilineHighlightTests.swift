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

    func testMultilineEditsMatchFreshColorsBracketMasksAndLineOffsets() throws {
        let suite = "EditorMultilineHighlightTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Blocks", source: "", context: LoomUIContext(theme: .light, localize: { $0 }))
        config.compilesSource = false
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)

        func check(_ source: String, _ changes: [(String, String)], checkEach: Bool = true) {
            config.source = source
            let editor = LoomEditorView(config)
            for (index, change) in changes.enumerated() {
                let edit = (editor.source as NSString).range(of: change.0)
                guard edit.location != NSNotFound else { return XCTFail(change.0) }
                editor.codeView.insertText(change.1, replacementRange: edit)
                guard checkEach || index == changes.count - 1 else { continue }
                config.source = editor.source
                let fresh = LoomEditorView(config)
                XCTAssertEqual(editor.codeView.textStorage, fresh.codeView.textStorage, change.0)
                XCTAssertEqual(editor.codeView.lineIndex.starts, fresh.codeView.lineIndex.starts, change.0)
                XCTAssertEqual(editor.codeView.lineIndex.totalLength, fresh.codeView.lineIndex.totalLength, change.0)
            }
        }

        let blocks = #"""
        /* Notes
        old note
        *gap/
        */
        Text("""
        row one
        row two
        ""gap"
        """)
        Text("Tail")
        Text("unfinished
        """#
        for separator in ["\n", "\r\n"] {
            check(blocks.replacingOccurrences(of: "\n", with: separator), [
                ("old note", "🌿 (1)"), ("row one", "🎨 [e\u{301}]"), ("row two", "short"),
                ("🌿 (1)", "A\(separator)B"), ("short", "Text(3)"), ("Tail", "Next"),
                ("gap", ""), ("gap", "")
            ])
        }
        check("¿\n/* start\u{2028}middle\u{2028}tail */\nText(2)", [("middle", "A\nB")])
        check("Text(1)\n/* start\nmiddle\ntail */\nText(2)", [("Text(1)", "¿"), ("middle", "Text(3)")], checkEach: false)
    }
}
