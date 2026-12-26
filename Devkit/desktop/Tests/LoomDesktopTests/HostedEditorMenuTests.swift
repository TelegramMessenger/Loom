#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class HostedEditorMenuTests: HostedEditorTestCase {
    private var opened: [(place: CGPoint, index: Int)] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try mountEditor(frame: CGRect(x: 20, y: 60, width: 300, height: 120))
        opened = []
        view.onHostSecondaryPointer = { [unowned self] event, point in
            opened.append((view.convert(event.locationInWindow, from: nil), editor.index(at: point)))
            return true
        }
        settle()
        for kind: UInt32 in 1...2 { mouse(kind, 60, 80, 0, 1, 0) }
        settle()
    }

    private func write(_ text: String, selecting selection: NSRange) {
        editor.setAttributedText(NSAttributedString(string: text, attributes: editor.typingAttributes))
        editor.select(selection)
        settle()
    }

    private func menuKey(_ modifiers: UInt32 = 0) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "menu"))), modifiers)
        settle()
    }

    func testTheMenuKeyOpensTheMenuOfTheFocusedEditorUnderItsCaret() throws {
        write("first line\nsecond", selecting: NSRange(location: 3, length: 0))
        try menuKey()
        let caret = editor.caretRect(at: 3), place = try XCTUnwrap(opened.first).place
        XCTAssertEqual(opened.map(\.index), [3])
        XCTAssertEqual(place.x, caret.minX, accuracy: 1)
        XCTAssertEqual(place.y, caret.maxY, accuracy: 1)
    }

    func testTheSelectedTextIsUnderTheMenu() throws {
        let texts = [("hello world", 0, 11), ("hello world", 6, 1), ("\u{5E9}\u{5DC}\u{5D5}\u{5DD}", 1, 1), ("ok \u{1F44D}\u{1F3FD}", 0, 7), ("one\ntwo\n", 0, 8)]
        for (text, start, length) in texts {
            opened = []
            let selection = NSRange(location: start, length: length)
            write(text, selecting: selection)
            try menuKey()
            XCTAssertEqual(opened.count, 1, text)
            XCTAssertTrue(opened.allSatisfy { NSLocationInRange($0.index, selection) }, "\(text) \(opened)")
            XCTAssertEqual(editor.selection, selection)
        }
    }

    func testTheMenuOfACaretOutOfSightOpensInTheEditor() throws {
        write(Array(repeating: "line", count: 40).joined(separator: "\n"), selecting: NSRange(location: 199, length: 0))
        try menuKey()
        XCTAssertGreaterThan(editor.caretRect(at: 199).minY, view.bounds.maxY)
        XCTAssertEqual(opened.map(\.index), [199])
        XCTAssertEqual(opened.map(\.place.y), [view.bounds.maxY])
    }

    func testAHeldKeyAndAnEditorWithoutTheFocusOpenNothing() throws {
        write("text", selecting: NSRange(location: 1, length: 0))
        try menuKey(32)
        XCTAssertEqual(opened.count, 0)
        window.makeFirstResponder(nil)
        try menuKey()
        XCTAssertEqual(opened.count, 0)
        view.onHostSecondaryPointer = nil
        window.makeFirstResponder(view)
        XCTAssertFalse(stage.openFocusedMenu())
    }
}
#endif
