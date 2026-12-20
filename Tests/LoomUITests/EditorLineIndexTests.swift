import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class EditorLineIndexTests: XCTestCase {
    func testFormatKeepsCaretOnIndentedLine() throws {
        for separator in ["\n", "\r\n"] {
            let source = ["VStack {", " Text(\"🐈\")", " Text(\"Target\")", "}"].joined(separator: separator)
            let suite = "EditorLineIndexTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var config = LoomEditorConfiguration(title: "Example", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
            config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
            let editor = LoomEditorView(config)
            let caret = (source as NSString).range(of: "Target").location
            editor.codeView.setSelectedRange(NSRange(location: caret, length: 0))
            editor.format()
            let expected = (editor.source as NSString).range(of: "Text(\"Target\")").location
            XCTAssertNotEqual(editor.source, source)
            XCTAssertEqual(editor.codeView.selectedRange(), NSRange(location: expected, length: 0))

            let lines = ["VStack {", "", "  ", " Text(\"One", "", "", "Two\")", "", "", " Text(\"One\")", "}"]
            let draft = lines.joined(separator: separator)
            for marker in ["Two", "Text(\"One\")"] {
                editor.setSource(draft)
                editor.codeView.setSelectedRange((draft as NSString).range(of: marker))
                editor.format()
                let start = (editor.source as NSString).range(of: marker).location
                XCTAssertEqual(editor.codeView.selectedRange(), NSRange(location: start, length: 0))
            }
        }
    }

    func testRealEditsKeepUTF16LineOffsetsInSync() throws {
        let source = "VStack {\r\n  Text(\"👩🏽‍💻abc\")\r\n  Text(\"Other\")\n}\n"
        let suite = "EditorLineIndexTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Example", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.compilesSource = false
        let editor = LoomEditorView(config)

        for (old, new) in [("abc", "a"), ("👩🏽‍💻", "é"), ("Other", "abc"), ("\r\n", ""),
                           ("abc", "abc\r\nnew"), ("}\n", "}")] {
            let range = (editor.source as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound)
            editor.codeView.insertText(new, replacementRange: range)
            var fresh = LineOffsetIndex()
            fresh.rebuild(editor.source)
            XCTAssertEqual(editor.codeView.lineIndex.starts, fresh.starts)
            XCTAssertEqual(editor.codeView.lineIndex.totalLength, fresh.totalLength)
        }
    }
}
