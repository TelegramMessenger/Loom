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

    func testDistantLineRectsMatchFreshLayoutAfterEdits() throws {
        let frame = NSRect(x: 0, y: 0, width: 340, height: 240)
        let editor = LoomCodeEditorView(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = editor
        defer { window.contentView = nil }
        let rows = String(repeating: "Text(\"Café 👩‍💻\")\r\n", count: 160)
        editor.setText("Text(\"Title\")\r\n" + rows + "Text(\"End\")\r\n", language: .loom)
        let view = try textView(editor)
        let layout = try XCTUnwrap(view.layoutManager)
        XCTAssertFalse(layout.allowsNonContiguousLayout)
        let initialEnd = try XCTUnwrap(view.lineRect(at: editor.text.utf16.count))
        let wrapped = String(repeating: "Long label ", count: 12)
        let split = "A\")\r\nText(\"B"
        let edits = [("Title", wrapped, true), (wrapped, "Short", true), ("Short", split, false), (split, "Title", false)]
        for (old, new, reuse) in edits {
            let range = (editor.text as NSString).range(of: old)
            guard range.location != NSNotFound else { return XCTFail("Missing edit target") }
            view.insertText(new, replacementRange: range)
            XCTAssertEqual(layout.allowsNonContiguousLayout, reuse)
            let fresh = LoomCodeEditorView(frame: frame)
            fresh.setText(editor.text, language: .loom)
            let reference = try textView(fresh)
            let end = (editor.text as NSString).range(of: "End").location
            guard end != NSNotFound else { return XCTFail("Missing last line") }
            for index in [end, editor.text.utf16.count, 0] {
                XCTAssertEqual(try XCTUnwrap(view.lineRect(at: index)), try XCTUnwrap(reference.lineRect(at: index)))
            }
            if new == wrapped {
                XCTAssertGreaterThan(try XCTUnwrap(view.lineRect(at: editor.text.utf16.count)).minY, initialEnd.minY)
            }
        }
        view.scrollToEndOfDocument(nil)
        let tail = (editor.text as NSString).range(of: "End")
        view.insertText("Last", replacementRange: tail)
        XCTAssertFalse(layout.allowsNonContiguousLayout)
        view.scrollToBeginningOfDocument(nil)
        view.insertText("A", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(layout.allowsNonContiguousLayout)
        view.setFrameSize(NSSize(width: view.frame.width - 80, height: view.frame.height))
        XCTAssertFalse(layout.allowsNonContiguousLayout)
        view.insertText("B", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(layout.allowsNonContiguousLayout)
        editor.setText(String(repeating: "Text(\"Next\")\n", count: 160), language: .loom)
        XCTAssertFalse(layout.allowsNonContiguousLayout)
        view.insertText("X", replacementRange: NSRange(location: 6, length: 0))
        XCTAssertFalse(layout.allowsNonContiguousLayout)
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
