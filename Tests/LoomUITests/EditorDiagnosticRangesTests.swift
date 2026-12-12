import AppKit
import LoomCompiler
@testable import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest

final class EditorDiagnosticRangesTests: XCTestCase {
    func testBatchRangesMatchIndividualRangesForMixedLineEndings() {
        let source = "\nCafé 👩🏽‍🚀\r\nText(\"é\")\n\nstate name = \"e\u{301}\"\n"
        let locations: [(line: Int, column: Int)] = [(6, 8), (2, 6), (0, 0), (3, 1), (12, 1), (2, 1), (4, 3), (3, -1), (1, 1)]
        let expected = locations.map { LoomSyntax.range(source, line: $0.line, column: $0.column) }
        XCTAssertEqual(LoomSyntax.diagnosticRanges(source, locations: locations), expected)
    }

    func testEmbeddedEditorPreservesRangesAndGutterSeverity() throws {
        _ = NSApplication.shared
        let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let scroll = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSScrollView }.first)
        let view = try XCTUnwrap(scroll.documentView as? LoomCodeTextView)
        let ruler = try XCTUnwrap(scroll.verticalRulerView as? LineNumberRuler)
        let source = "VStack {\r\n  Text(\"👩🏽‍💻 Cafe\u{301}\")\n}\n"
        editor.setText(source, language: .loom)
        let diagnostics = [
            LoomCodeDiagnostic(line: 3, column: 0, message: "Warning", isError: false),
            LoomCodeDiagnostic(line: 0, column: 1, message: "Global"),
            LoomCodeDiagnostic(line: 2, column: 9, message: "First error"),
            LoomCodeDiagnostic(line: 2, column: 3, message: "Another warning", isError: false),
            LoomCodeDiagnostic(line: 8, column: 1, message: "Past end"),
        ]
        editor.setDiagnostics(diagnostics)
        let expected = diagnostics.filter { $0.line > 0 }.map { item in
            let range = LoomSyntax.range(source, line: item.line, column: max(1, item.column))
            return CodeDiagnosticMark(line: item.line, column: item.column, range: range, message: item.message, isError: item.isError, hasQuickFix: false)
        }
        XCTAssertEqual(view.diagnosticMarks, expected)
        XCTAssertEqual(ruler.errorLine, 2)
        XCTAssertEqual(ruler.diagnosticLines, [2: true, 3: false, 8: true])
        editor.setDiagnostics([diagnostics[1]])
        XCTAssertTrue(view.diagnosticMarks.isEmpty)
        XCTAssertNil(ruler.errorLine)
        XCTAssertTrue(ruler.diagnosticLines.isEmpty)
    }

    func testMarksKeepWarningOrderAndQuickFixAvailability() throws {
        _ = NSApplication.shared
        let line = "    Text(\"🧑🏽‍💻 Café\").frame(width: 24).padding(1)"
        let source = "VStack {\r\n\(line)\n}\n"
        let frame = NSRect(x: 0, y: 0, width: 1240, height: 800)
        let config = LoomEditorConfiguration(title: "Diagnostic ranges", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        let editor = LoomEditorView(config, frame: frame, backgroundCompilation: true)
        let padding = try XCTUnwrap(line.range(of: ".padding"))
        let column = line.distance(from: line.startIndex, to: padding.lowerBound) + 1
        let warning = LoomCompilation.Failure(message: "padding after a fixed .frame", line: 2, column: column)
        editor.updateDiagnostics([.init(message: "late", line: 3, column: 1), .init(message: "global"), warning,
                                  .init(message: warning.message, line: warning.line, column: warning.column, transient: true)])
        let marks = editor.codeView.diagnosticMarks
        XCTAssertEqual(marks.map(\.line), [3, 2, 2])
        XCTAssertEqual(marks.map(\.hasQuickFix), [false, true, false])
        XCTAssertEqual(marks.map(\.range), marks.map { LoomSyntax.range(source, line: $0.line, column: $0.column) })
        editor.codeView.string = "Text(\"changed\")"
        XCTAssertNil(editor.quickFix(for: warning))
    }

    func testReopeningDiagnosticsUsesQuickFixesForTheCurrentSourceAndRows() throws {
        _ = NSApplication.shared
        let suite = "EditorDiagnosticRangesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = #"Text("Café").frame(width: 40).padding(2)"#
        var config = LoomEditorConfiguration(title: "Diagnostics", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1240, height: 800), backgroundCompilation: true)
        let padding = try XCTUnwrap(source.range(of: ".padding"))
        let column = source.distance(from: source.startIndex, to: padding.lowerBound) + 1
        let warning = LoomCompilation.Failure(message: "padding after a fixed .frame", line: 1, column: column)
        let transient = LoomCompilation.Failure(message: warning.message, line: 1, column: column, transient: true)
        let global = LoomCompilation.Failure(message: "global")

        func inspector(in view: NSView) -> NSTabView? {
            if let tabs = view as? NSTabView { return tabs }
            return view.subviews.lazy.compactMap { inspector(in: $0) }.first
        }
        let tabs = try XCTUnwrap(inspector(in: editor))
        func fixes() throws -> [Bool] {
            editor.selectBottomTab("state")
            editor.selectBottomTab("diagnostics")
            let host = try XCTUnwrap(tabs.selectedTabViewItem?.view as? LoomChromeHostView)
            let items = try XCTUnwrap(host.loomView.runtime.value(of: "items")?.asList)
            XCTAssertEqual(items.count, editor.diagnostics.count)
            return items.compactMap { item in
                guard case let .record(row) = item, case let .bool(available)? = row["hasQuickFix"] else { return nil }
                return available
            }
        }

        editor.updateDiagnostics([global, warning, transient])
        XCTAssertEqual(try fixes(), [false, true, false])
        editor.codeView.string = source.replacingOccurrences(of: "padding", with: "margin")
        XCTAssertEqual(try fixes(), [false, false, false])
        editor.codeView.string = source
        XCTAssertEqual(try fixes(), [false, true, false])
        editor.updateDiagnostics([transient, global, warning])
        XCTAssertEqual(try fixes(), [false, false, true])

        editor.codeView.string = #"Téxt("Summary")"#
        editor.updateDiagnostics([.init(message: "unknown view Téxt", line: 1, column: 1)], isError: true)
        XCTAssertEqual(try fixes(), [true])
        editor.codeView.string = "Te\u{301}xt(\"Summary\")"
        XCTAssertEqual(editor.diagnosticSource, editor.source)
        XCTAssertEqual(try fixes(), [false])
        editor.updateDiagnostics([])
        XCTAssertEqual(try fixes(), [])
    }
}
