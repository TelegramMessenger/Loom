import AppKit
import LoomCompiler
import LoomTools
import LoomUI
import XCTest

final class EditorFocusLayoutTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    func testFocusModeHidesTheBottomPanelAndKeepsTheSavedLayout() throws {
        let store = try makeStore(), editor = makeEditor(store)
        var modes: [Bool] = []
        editor.onFocusModeChange = { modes.append($0) }
        XCTAssertTrue(editor.isBottomPanelVisible)
        editor.setFocusMode(true)
        XCTAssertFalse(editor.isBottomPanelVisible)
        XCTAssertFalse(store.bottomPanelCollapsed)
        XCTAssertTrue(makeEditor(store).isBottomPanelVisible)
        editor.setFocusMode(false)
        XCTAssertTrue(editor.isBottomPanelVisible)

        editor.setBottomPanelVisible(false)
        XCTAssertTrue(store.bottomPanelCollapsed)
        editor.setFocusMode(true)
        editor.setBottomPanelVisible(true)
        XCTAssertTrue(store.bottomPanelCollapsed)
        editor.setFocusMode(false)
        XCTAssertFalse(editor.isBottomPanelVisible)
        XCTAssertTrue(store.bottomPanelCollapsed)
        XCTAssertEqual(modes, [true, false, true, false])
    }

    private func makeStore() throws -> LoomEditorLayoutStore {
        let suite = "loom-editor-focus-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return LoomEditorLayoutStore(defaults: defaults)
    }

    private func makeEditor(_ store: LoomEditorLayoutStore) -> LoomEditorView {
        var config = LoomEditorConfiguration(title: "First", source: #"Text("Ready")"#, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = store
        let editor = LoomEditorView(config), window = makeWindow(editor, style: [.titled])
        addTeardownBlock {
            editor.releasePreviewRuntime()
            window.close()
        }
        return editor
    }
}
