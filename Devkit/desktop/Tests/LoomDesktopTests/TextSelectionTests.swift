@testable import LoomDesktop
import LoomCompiler
import XCTest

final class TextSelectionTests: XCTestCase {
    private func piece(_ text: String, _ offset: Int, _ unit: TextSelection.Unit) -> String {
        String(decoding: Array(text.utf8)[TextSelection.span(text, offset, unit)], as: UTF8.self)
    }

    func testUnitsKeepWholeCharacters() {
        XCTAssertEqual(piece("Héllo wörld_1!", 2, .word), "Héllo")
        XCTAssertEqual(piece("Héllo wörld_1!", 8, .word), "wörld_1")
        XCTAssertEqual(piece("Héllo wörld_1!", 15, .word), "!")
        XCTAssertEqual(piece("a 👩‍👧 b", 5, .word), "👩‍👧")
        XCTAssertEqual(piece("one\ntwo three\nfour", 6, .paragraph), "two three")
        XCTAssertEqual(piece("one\ntwo", 0, .whole), "one\ntwo")
        XCTAssertEqual(TextSelection.span("é", 1, .character), 0..<0)
        for unit in [TextSelection.Unit.character, .word, .paragraph, .whole] { XCTAssertEqual(TextSelection.span("", 4, unit), 0..<0) }
    }

    func testADoubleClickSelectsTheWordUnderThePointerInBothDirections() throws {
        prepareDesktopText()
        let size = CGSize(width: 400, height: 100)
        func open(_ text: String) throws -> Screen {
            let screen = try Screen(document: LoomCompiler.compile("Text(\"\(text)\").selectable().frame(width: 400, height: 100)"), title: "", size: size, state: [:])
            screen.frame(size, scale: 1, time: 0)
            return screen
        }
        for words in [["one", "two", "three"], ["שלום", "עולם", "טוב"], ["שלום", "abc", "עולם"], ["one", "שלום", "two"]] {
            let screen = try open(words.joined(separator: " "))
            let placed = screen.type.placed(screen.runtime.root)
            var byte = 0
            for word in words {
                for letter in word {
                    let rect = try XCTUnwrap(placed.rects(byte..<byte + letter.utf8.count).first)
                    byte += letter.utf8.count
                    for part in [0.1, 0.4, 0.6, 0.9] {
                        let p = CGPoint(x: rect.minX + rect.width * part, y: rect.midY)
                        screen.down(p, button: 0, clicks: 2, modifiers: 0)
                        screen.up(p, button: 0, clicks: 2, modifiers: 0)
                        XCTAssertEqual(screen.selectedText, word, "\(letter) at \(part)")
                    }
                }
                byte += 1
            }
        }
        for (line, away) in [("one two", 40.0), ("שלום עולם", -40.0)] {
            let screen = try open(line + "\\nthree")
            let placed = screen.type.placed(screen.runtime.root), whole = try XCTUnwrap(placed.rects(0..<line.utf8.count).first)
            let start = CGPoint(x: away > 0 ? whole.minX + 4 : whole.maxX - 4, y: whole.midY), end = CGPoint(x: (away > 0 ? whole.maxX : whole.minX) + away, y: whole.midY)
            screen.down(start, button: 0, clicks: 2, modifiers: 0)
            screen.move(end, held: true)
            XCTAssertEqual(screen.selectedText, line)
            screen.up(end, button: 0, clicks: 2, modifiers: 0)
        }
    }
}
