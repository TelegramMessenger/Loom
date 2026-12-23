import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class EditorChromeDocumentsTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    func testEditorDocumentsCompileWithTheirInitialBindings() throws {
        let panels: [(String, String, Value)] = [
            (EditorChromeDocuments.consentGate, "detail", .string("")),
            (EditorChromeDocuments.previewBar, "themes", .list([.string("Day"), .string("Night")])),
            (EditorChromeDocuments.statusBar, "statusSummary", .string("Ready")),
            (EditorChromeDocuments.bottomHeader, "selected", .string("state")),
            (EditorChromeDocuments.diagnosticsList, "items", .list([])),
            (EditorChromeDocuments.testsList, "running", .bool(false)),
            (EditorChromeDocuments.tabsBar, "activeIndex", .int(-1)),
            (EditorChromeDocuments.paletteList, "selectedIndex", .int(0))
        ]
        for (source, key, initial) in panels {
            let document = try LoomCompiler.compile(source, trust: .app)
            let runtime = LoomRuntime(document: document, trust: .app)
            XCTAssertEqual(runtime.value(of: key), initial, key)
        }
    }

    func testToolbarStateEnablesInstallAndEmitsItsAction() throws {
        let document = try LoomCompiler.compile(EditorChromeDocuments.toolbar, trust: .app)
        let runtime = LoomRuntime(document: document, trust: .app)
        let sink = Sink()
        runtime.delegate = sink
        func installButton() -> Element? {
            var button: Element?
            runtime.root.forEachDescendant { if $0.style.id == "tb.install" { button = $0 } }
            return button
        }

        var state = LoomEditorToolbarState()
        state.apply { key, initial in
            XCTAssertEqual(runtime.value(of: key), initial, key)
        }
        XCTAssertNil(installButton())

        state.install = .idle
        state.installTitle = "Apply"
        state.test = .passed
        state.testSummary = "3/3"
        state.apply(to: runtime.set)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "installTitle"), .string("Apply"))
        XCTAssertEqual(runtime.value(of: "testBadge"), .string("3/3"))
        XCTAssertEqual(runtime.value(of: "testState"), .string("passed"))
        let button = try XCTUnwrap(installButton())
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(sink.events.count, 1)
        XCTAssertEqual(sink.events.first?.0, "action")
        XCTAssertEqual(sink.events.first?.1, [.string("install")])
    }
}
