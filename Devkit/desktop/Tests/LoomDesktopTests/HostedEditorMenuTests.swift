#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomNavigation
@testable import LoomUI
import XCTest

class EditorWindowTestCase: XCTestCase {
    private let size = CGSize(width: 400, height: 300)
    var window: LoomViewWindow!
    var stage: DesktopStage!
    var view: LoomView!
    var editor: LoomTypesetEditor!

    override func setUpWithError() throws {
        prepareDesktopText()
        DesktopStage.install()
    }

    func showEditor(y: CGFloat = 60, height: CGFloat, above page: LoomView? = nil, spelling: Bool = false) throws {
        view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), frame: CGRect(x: 20, y: y, width: 300, height: height), trust: .app)
        window = LoomViewWindow(size: size)
        if let page { window.root.addSubview(page) }
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Editor")
        stage.show()
        editor = LoomTypesetEditor()
        editor.caretBlinkInterval = 0
        if spelling { editor.isContinuousSpellCheckingEnabled = true }
        editor.attach(to: view)
    }

    func settle() { stageFrames(size, 4, step: 0.5) }

    func focusEditor() {
        settle()
        for kind: UInt32 in 1...2 { mouse(kind, 60, 80, 0, 1, 0) }
        settle()
    }

    override func tearDown() {
        editor?.detach()
        Desktop.leaveStage()
        (window, stage, view, editor) = (nil, nil, nil, nil)
    }
}

final class HostedEditorMenuTests: EditorWindowTestCase {
    private var opened: [(place: CGPoint, index: Int)] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try showEditor(height: 120)
        opened = []
        view.onHostSecondaryPointer = { [unowned self] event, point in
            opened.append((view.convert(event.locationInWindow, from: nil), editor.index(at: point)))
            return true
        }
        focusEditor()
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
