import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class ToolPaneDocumentTests: XCTestCase {
    func testEveryControlDrivesTheModelAndTheValuesStay() throws {
        var pane = ToolPaneState(), pressed: [Int] = []
        pane.reset(help: "Help")
        let check = ToolPaneControl(.check, "Keys") { pressed.append($0) }, field = ToolPaneControl(.field, "Key"), menu = ToolPaneControl(.menu, "Scale") { pressed.append($0) }
        menu.choices = ["Display", "2×"]
        pane.controls = [check, field, menu]
        let view = LoomRuntime(document: try LoomCompiler.compile(EditorChromeDocuments.toolPane, trust: .app), trust: .app), sink = RuntimeSink()
        sink.onEmit = { name, args in pane.handle(name, args) }
        view.delegate = sink
        for (name, value) in pane.values { view.set(name, value) }
        _ = view.flush()
        var button: Element?
        view.root.forEachDescendant { if $0.style.id == "tool.0" { button = $0 } }
        view.perform(action: try XCTUnwrap(button?.style.onTap), on: button)
        pane.handle("input", [1, "count"])
        pane.handle("choose", [2, 1])
        pane.handle("choose", [2, 9])
        XCTAssertEqual(pressed, [1, 1])
        XCTAssertEqual([field.stringValue, menu.titleOfSelectedItem, Dictionary(uniqueKeysWithValues: pane.values)["first"]?.asString], ["count", "2×", "count"])
        pane.text = (1...250).map(String.init).joined(separator: "\n")
        let parts = Dictionary(uniqueKeysWithValues: pane.values)["parts"]?.asList ?? []
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts.compactMap(\.asString).joined(separator: "\n"), pane.text)
        for dark in [false, true] {
            let colors = EditorDesignPalette.chromeColors(dark: dark)
            XCTAssertEqual(colors["text"], EditorDesignPalette.text(dark: dark))
            XCTAssertEqual(colors["editorBg"], EditorDesignPalette.editorBackground(dark: dark))
        }
    }
}
