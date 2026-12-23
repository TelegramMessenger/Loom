import AppKit
import LoomCompiler
import LoomUI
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
        XCTAssertEqual(view.popup.selected?.label, label)
        view.doCommand(by: command)
        return editor.text
    }

    func testCompletionPanelUpdatesItsDocumentationAndReturnsToAPlainList() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let popup = CompletionPopup()
        defer {
            popup.hide()
            window.close()
        }
        let plain = LoomCompletionItem(label: "total", insert: "total", detail: "", kind: .field)
        let doc = LoomDocEntry(name: "top", category: "Geometry", kind: .field, signature: "top: Int", returnType: "Int", summary: "")
        let top = LoomCompletionItem(label: doc.name, insert: doc.name, detail: "", kind: .field, doc: doc)
        let range = NSRange(location: 2, length: 1)
        let anchor = CGRect(x: 100, y: 300, width: 1, height: 16)
        popup.show(items: [plain, top], range: range, partial: "t", anchor: anchor, parent: window)
        let panel = try XCTUnwrap(window.childWindows?.first as? NSPanel)
        let detail = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? DocDetailView }.first)
        XCTAssertEqual(panel.frame.size, CGSize(width: 811, height: 210))
        XCTAssertFalse(detail.isHidden)
        XCTAssertEqual(detail.frame, CGRect(x: 451, y: 0, width: 360, height: 210))
        XCTAssertNil(detail.entry)
        popup.move(1)
        XCTAssertEqual(popup.selectedDoc, doc)
        XCTAssertEqual(detail.entry, doc)
        popup.show(items: [plain], range: range, partial: "t", anchor: anchor, parent: window)
        XCTAssertEqual(panel.frame.size, CGSize(width: 450, height: 48))
        XCTAssertTrue(detail.isHidden)
        XCTAssertNil(detail.entry)
        XCTAssertEqual(popup.selected, plain)
        XCTAssertEqual(popup.range, range)
        popup.hide()
        XCTAssertNil(panel.parent)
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

    func testTheEditorTypesTextWithLineBreaksAndPressesReturn() throws {
        let suite = "EditorCompletionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Typing", source: "", context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        config.compilesSource = false
        let editor = LoomEditorView(config)
        defer { editor.codeView.hidePopovers() }
        editor.type("// one\n// two")
        XCTAssertEqual(editor.source, "// one\n// two")
        editor.acceptCompletion()
        XCTAssertEqual(editor.source, "// one\n// two\n")
    }

    func testACompletionInsideMultilineTextLeavesTheSuffixAlone() throws {
        let source = "formatDate(0, \"\"\"\nsho|DateTime\n\"\"\")"
        let result = try accept(source, "short", using: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(result, "formatDate(0, \"\"\"\nshortDateTime\n\"\"\")")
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

    func testJSONCompletionAfterEscapedQuotesAndBackslashes() throws {
        for name in [#"📐 12\""#, #"C:\\"#, #"\\\""#] {
            let source = #"{"name":"\#(name)","key":"TiT|Suffix"}"#
            let result = try accept(source, "title", using: #selector(NSResponder.insertTab(_:)), language: .json)
            XCTAssertEqual(result, #"{"name":"\#(name)","key":"titleSuffix"}"#)
        }
    }

    func testEscapedQuotesDoNotStartJSONCompletions() {
        let item = LoomCompletionItem(label: "title", insert: "title", detail: "", kind: .field)
        let closed = #"{"name":"12\"""#
        let outside = LoomCodeEditorView.jsonCompletions(closed, cursor: closed.utf16.count, items: [item])
        XCTAssertTrue(outside.items.isEmpty)
        XCTAssertEqual(outside.range, NSRange(location: closed.utf16.count, length: 0))

        let head = "{\r\n  \"name\":\""
        let value = #"👋 say \"hi\"tit"#
        let inside = LoomCodeEditorView.jsonCompletions(head + value, cursor: (head + value).utf16.count, items: [item])
        XCTAssertTrue(inside.items.isEmpty)
        XCTAssertEqual(inside.range, NSRange(location: head.utf16.count, length: value.utf16.count))
    }

    func testJSONCompletionResetsAtCRAndLFButKeepsUnicodeSeparatorsInStrings() {
        let items = ["title", "time", "other"].map { LoomCompletionItem(label: $0, insert: $0, detail: "", kind: .field) }
        for head in ["\"unfinished\r\"", "\"unfinished\n\"", "\"unfinished\r\n\"", #""📐\#u{2028}12": ""#] {
            let empty = LoomCodeEditorView.jsonCompletions(head, cursor: head.utf16.count, items: items)
            XCTAssertEqual(empty.items.map(\.label), items.map(\.label))
            let result = LoomCodeEditorView.jsonCompletions(head + "Ti", cursor: head.utf16.count + 2, items: items)
            XCTAssertEqual(result.items.map(\.label), ["title", "time"])
            XCTAssertEqual(result.range, NSRange(location: head.utf16.count, length: 2))
        }
    }

    func testJSONCompletionRejectsOutOfBoundsCursors() {
        let head = #"{"key":""#
        let item = LoomCompletionItem(label: "title", insert: "title", detail: "", kind: .field)
        for cursor in [-1, head.utf16.count + 1] {
            let invalid = LoomCodeEditorView.jsonCompletions(head, cursor: cursor, items: [item])
            XCTAssertTrue(invalid.items.isEmpty)
            XCTAssertEqual(invalid.range, NSRange(location: cursor < 0 ? 0 : head.utf16.count, length: 0))
        }
    }
}
