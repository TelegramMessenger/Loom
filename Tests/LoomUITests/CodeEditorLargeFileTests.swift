import AppKit
import XCTest
@testable import LoomTools

final class CodeEditorLargeFileTests: XCTestCase {
    static func largeSource(bytes: Int) -> String {
        var lines = ["import ui", "state tick = 0", "state items = [1, 2, 3]"]
        var k = 0
        while lines.joined(separator: "\n").utf8.count < bytes {
            let terms = (0..<30).map { "(x * \($0 + k) + y) % 7" }.joined(separator: " + ")
            lines.append("func cell\(k)(x, y) = \(terms) + (tick > \(k) ? \"a\\(x)\" : \"b\") .count")
            lines.append("// helper \(k) with a \"quoted\" comment")
            k += 1
        }
        lines.append("Text(\"\\(cell0(tick, 2))\")")
        return lines.joined(separator: "\n")
    }

    private func textView(_ editor: LoomCodeEditorView) throws -> LoomCodeTextView {
        try XCTUnwrap(editor.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? LoomCodeTextView }.first)
    }

    func testLoomEditsMatchFullHighlight() throws {
        let source = "state tick = 0\nfunc label(x) = \"v \\(x) \" + str(tick) // note\nVStack {\n    Text(label(tick)).font(.title)\n    Button(\"Go\") { tick += 1 }\n}\n"
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        editor.setText(source, language: .loom)
        let view = try textView(editor)
        func replace(_ old: String, with new: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let range = (editor.text as NSString).range(of: old)
            XCTAssertNotEqual(range.location, NSNotFound, file: file, line: line)
            view.insertText(new, replacementRange: range)
            let full = LoomCodeEditorView(frame: editor.frame)
            full.setText(editor.text, language: .loom)
            XCTAssertEqual(try XCTUnwrap(view.textStorage), try XCTUnwrap(try textView(full).textStorage), file: file, line: line)
        }
        try replace("tick += 1", with: "tick += 2")
        try replace("label(x)", with: "label(x, y)")
        try replace("\"Go\"", with: "\"Go")
        try replace("\"Go", with: "\"Go\"")
        try replace("// note", with: "/* open")
        try replace("/* open", with: "/* closed */")
        try replace(".font(.title)", with: "")
        try replace("VStack", with: "HStack")
        try replace("state tick = 0\n", with: "")
        try replace("Text(", with: "Text(\"\\(tick)\" + ")
    }

    func testLargeFileEditStaysIncremental() throws {
        let source = Self.largeSource(bytes: 130_000)
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let clock = { CFAbsoluteTimeGetCurrent() }
        var start = clock()
        editor.setText(source, language: .loom)
        let set = clock() - start
        let view = try textView(editor)
        start = clock()
        for k in 0..<5 { view.insertText("z", replacementRange: NSRange(location: 2000 + k, length: 0)) }
        let edit = (clock() - start) / 5
        print(String(format: "large file %d bytes: setText %.1f ms, edit %.1f ms", source.utf8.count, set * 1000, edit * 1000))
        let full = LoomCodeEditorView(frame: editor.frame)
        full.setText(editor.text, language: .loom)
        XCTAssertEqual(try XCTUnwrap(view.textStorage), try XCTUnwrap(try textView(full).textStorage))
        XCTAssertLessThan(edit, set)
    }
}
