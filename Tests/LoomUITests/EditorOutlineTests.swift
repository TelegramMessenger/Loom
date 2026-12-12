import AppKit
import XCTest
import LoomCore
@testable import LoomUI
@testable import LoomTools

final class EditorOutlineTests: XCTestCase {
    private func withPreview(_ source: String, _ check: (LoomEditorView, LoomView) throws -> Void) throws {
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
        let suite = "EditorOutlineTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = LoomEditorConfiguration(title: "Songs", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        config.layoutStore = LoomEditorLayoutStore(defaults: defaults)
        let editor = LoomEditorView(config)
        let window = NSWindow(contentRect: editor.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        defer { window.close() }
        editor.layoutSubtreeIfNeeded()
        let preview = try XCTUnwrap(editor.preview)
        preview.updateNow()
        try check(editor, preview)
    }

    private func check(_ editor: LoomEditorView, _ preview: LoomView, at offset: Int) throws -> [Element] {
        editor.select(NSRange(location: offset, length: 0))
        let matches = preview.elements { editor.outlinedNodes.contains($0.node) }
        let host = try XCTUnwrap(preview.content.sublayers?.first { $0.name == "loom.inspect" })
        let outlines = (host.sublayers ?? []).filter { !$0.isHidden }
        let frames = matches.map { preview.renderedFrame($0) }.filter { !$0.isEmpty }
        XCTAssertEqual(outlines.map(\.frame), frames.map(\.integral))
        return matches
    }

    func testCaretOutlinesFollowChangesToRepeatedRows() throws {
        try withPreview("""
        state rows = 2
        VStack {
            for i in range(rows) { Text("Playlist").frame(height: 32) }
            Text("Footer").frame(height: 24)
        }
        """) { editor, preview in
            let title = (editor.source as NSString).range(of: "Playlist").location
            let footer = (editor.source as NSString).range(of: "Footer").location
            XCTAssertEqual(try check(editor, preview, at: title).count, 2)
            XCTAssertEqual(try check(editor, preview, at: title + 1).count, 2)
            XCTAssertEqual(try check(editor, preview, at: footer).count, 1)
            XCTAssertEqual(try check(editor, preview, at: title + 2).count, 2)
            preview.runtime.set("rows", .int(3))
            preview.updateNow()
            XCTAssertEqual(try check(editor, preview, at: title + 3).count, 3)
            let onUpdate = preview.onUpdate
            preview.onUpdate = nil
            defer { preview.onUpdate = onUpdate }
            preview.runtime.set("rows", .int(1))
            preview.updateNow()
            XCTAssertEqual(try check(editor, preview, at: title + 4).count, 1)
        }
    }

    func testCaretOutlinesFollowTheChosenAlternativeWithoutAFlush() throws {
        try withPreview("""
        ViewThatFits {
            Text("Playlist").frame(width: 80, height: 24)
            Text("Other").frame(width: 40, height: 24)
        }
        """) { editor, preview in
            let title = (editor.source as NSString).range(of: "Playlist").location
            let fits = try XCTUnwrap(preview.elements { $0.kind == .fits }.first)
            XCTAssertEqual(try check(editor, preview, at: title).count, 1)
            fits.fitsChoice = 1
            XCTAssertTrue(try check(editor, preview, at: title + 1).isEmpty)
        }
    }

    func testCaretOutlinesFollowRealizedRowsAfterScrolling() throws {
        try withPreview("""
        ScrollView {
            List { for i in range(500) { Text("Playlist").frame(height: 40) } }
        }.fillHeight().id("songs")
        """) { editor, preview in
            let title = (editor.source as NSString).range(of: "Playlist").location
            XCTAssertEqual(preview.runtime.lazyForEaches.count, 1)
            let first = try check(editor, preview, at: title)
            XCTAssertFalse(first.isEmpty)
            XCTAssertTrue(preview.scroll(id: "songs", toOffset: 12000, animated: false))
            let next = try check(editor, preview, at: title + 1)
            XCTAssertFalse(next.isEmpty)
            XCTAssertNotEqual(first.map(ObjectIdentifier.init), next.map(ObjectIdentifier.init))
        }
    }
}
