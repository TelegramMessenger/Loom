import AppKit
import LoomCompiler
import XCTest
@testable import LoomTools

final class EditorCompletionTests: XCTestCase {
    private func accept(_ marked: String, _ label: String, using command: Selector, language: LoomCodeEditorView.Language = .loom) throws -> String {
        let marker = (marked as NSString).range(of: "|")
        let source = (marked as NSString).replacingCharacters(in: marker, with: "")
        let frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = LoomCodeEditorView(frame: frame)
        window.contentView = editor
        editor.jsonCompletions = [LoomCompletionItem(label: "title", insert: "title", detail: "", kind: .field)]
        editor.setText(source, language: language)
        let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
        let view = try XCTUnwrap(scroll.documentView as? LoomCodeTextView)
        defer { view.hidePopovers() }
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: marker.location, length: 0))
        view.complete(nil)
        let index = try XCTUnwrap(view.popup.items.firstIndex { $0.label == label })
        view.popup.move(index)
        view.doCommand(by: command)
        return editor.text
    }

    func testCompletionReplacesTheRestOfTheBinding() throws {
        let states = "state title = \"Before\"\nstate titleOverride = \"After\"\n"
        let source = states + #"TextField("🗂", text: $tit|le)"#
        let result = try accept(source, "titleOverride", using: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(result, states + #"TextField("🗂", text: $titleOverride)"#)
        XCTAssertNoThrow(try LoomCompiler.compile(result))
        let start = states + #"TextField("🗂", text: $|title)"#
        XCTAssertEqual(try accept(start, "titleOverride", using: #selector(NSResponder.insertNewline(_:))), result)
    }

    func testCompletionInsideInterpolationKeepsTheSurroundingText() throws {
        let states = "state title = \"Before\"\nstate titleOverride = \"After\"\n"
        let source = states + #"Text("\(title) to \(tit|le) today")"#
        let result = try accept(source, "titleOverride", using: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(result, states + #"Text("\(title) to \(titleOverride) today")"#)
    }

    func testCompletionKeepsExistingArgumentsAndInsertsNewOnesWhenNeeded() throws {
        let enter = #selector(NSResponder.insertNewline(_:))
        XCTAssertEqual(try accept(#"Tex|t("Hello").bold()"#, "Text", using: enter), #"Text("Hello").bold()"#)
        XCTAssertEqual(try accept(#"Text("Hello").pad|ding(8)"#, "padding", using: enter), #"Text("Hello").padding(8)"#)
        XCTAssertEqual(try accept(#"Text("Hello").|padding(8)"#, "padding", using: enter), #"Text("Hello").padding(8)"#)
        XCTAssertEqual(try accept(#"Tex|t /* inline */ ("Hello")"#, "Text", using: enter), #"Text /* inline */ ("Hello")"#)
        XCTAssertEqual(try accept("Tex|", "Text", using: enter), #"Text("")"#)
        XCTAssertEqual(try accept("Physics(pa|used: true) { Rect() }", "paused", using: enter), "Physics(paused: true) { Rect() }")
    }

    func testACompletionInsideMultilineTextLeavesTheSuffixAlone() throws {
        let source = "Text(\"\"\"\nTex|tOnlyHere\n\"\"\")"
        let result = try accept(source, "Text", using: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(result.hasSuffix("tOnlyHere\n\"\"\")"))
    }

    func testInsertingAnArgumentLabelPreservesTheExistingValue() throws {
        let tab = #selector(NSResponder.insertTab(_:))
        XCTAssertEqual(try accept("Physics(|true) { Rect() }", "paused", using: tab), "Physics(paused: true) { Rect() }")
        XCTAssertEqual(try accept("Physics(pa|enabled) { Rect() }", "paused", using: tab), "Physics(paused: enabled) { Rect() }")
    }

    func testJSONCompletionKeepsTheRestOfTheString() throws {
        let result = try accept(#"{"key":"tit|Suffix"}"#, "title", using: #selector(NSResponder.insertTab(_:)), language: .json)
        XCTAssertEqual(result, #"{"key":"titleSuffix"}"#)
    }
}
