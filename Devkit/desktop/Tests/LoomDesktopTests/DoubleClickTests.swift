@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class DoubleClickTests: XCTestCase {
    private func selectBothHalves(of offsets: [Int], in screen: Screen) {
        var session: UInt32?
        screen.onFieldSync = { field, _ in session = field?.session }
        screen.click(CGPoint(x: 100, y: 50))
        guard let session else { return }
        for offset in offsets {
            guard let start = screen.caret(session, offset..<offset), let end = screen.caret(session, offset + 1..<offset + 1) else { return }
            for part in [0.25, 0.75] {
                let point = CGPoint(x: start.minX + (end.minX - start.minX) * part, y: start.midY)
                screen.click(point, clicks: 2)
                screen.key("c", modifiers: 16)
            }
        }
    }

    func testBothHalvesOfALetterSelectItsWord() throws {
        let document = try LoomCompiler.compile("""
        state note = "one two, three"
        VStack { TextField("Note", text: $note).fillWidth() }
        """)
        let size = CGSize(width: 300, height: 100), copy = Screen.copy
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var copied: [String] = []
        Screen.copy = { copied.append($0); return true }
        defer { Screen.copy = copy }
        _ = try captureData(size, frame: { screen.frame(size, scale: $0, time: 0) }, step: { _ in
            self.selectBothHalves(of: [0, 2, 3, 4, 6, 9], in: screen)
            return false
        })
        XCTAssertEqual(copied, ["one", "one", "one", "one", " ", " ", "two", "two", "two", "two", "three", "three"])
    }
}
