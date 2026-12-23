import Foundation
@testable import LoomUI
import XCTest

final class TextCheckingCommandTests: XCTestCase {
    func testEveryToggleIsACommandThatIsAlwaysAllowed() {
        XCTAssertEqual(TextCheckingToggle.allCases.count, 9)
        for toggle in TextCheckingToggle.allCases {
            XCTAssertEqual(TextCheckingCommand(toggle.rawValue), .toggle(toggle))
            XCTAssertEqual(TextCheckingCommand(toggle.rawValue)?.isAllowed(isEditable: false, textLength: 0), true)
        }
    }

    func testCheckingNeedsTextAndChangingNeedsAnEditableField() {
        for name in ["checkSpelling:", "showGuessPanel:"] {
            XCTAssertEqual(TextCheckingCommand(name)?.isAllowed(isEditable: true, textLength: 0), false, name)
            XCTAssertEqual(TextCheckingCommand(name)?.isAllowed(isEditable: false, textLength: 1), true, name)
        }
        for name in ["ignoreSpelling:", "learnSpelling:", "changeSpelling:"] {
            XCTAssertEqual(TextCheckingCommand(name)?.isAllowed(isEditable: false, textLength: 9), false, name)
            XCTAssertEqual(TextCheckingCommand(name)?.isAllowed(isEditable: true, textLength: 0), true, name)
        }
    }

    func testOtherCommandsAreLeftToTheMenu() {
        for name in ["uppercaseWord:", "startSpeaking:", "checkSpelling", "togglecontinuousSpellChecking:", ""] {
            XCTAssertNil(TextCheckingCommand(name), name)
        }
    }

    func testEveryCheckingItemOfTheMenuIsKnown() {
        func actions(_ items: [TextEditorMenuItem]) -> [String] {
            items.flatMap { item -> [String] in
                switch item {
                case let .command(_, action), let .choice(_, action, _): return [action]
                case let .submenu(_, _, items): return actions(items)
                case .separator, .share, .note: return []
                }
            }
        }
        var menu = TextEditorMenu()
        menu.misspelling = .init(range: NSRange(location: 0, length: 3), word: "teh", guesses: ["the"])
        let known = Set(actions(menu.items).filter { TextCheckingCommand($0) != nil })
        XCTAssertEqual(known, Set(TextCheckingToggle.allCases.map(\.rawValue) + ["checkSpelling:", "showGuessPanel:", "ignoreSpelling:", "learnSpelling:"]))
    }

    func testAMarkReadsSpellingBeforeGrammar() {
        XCTAssertNil(LoomTextCheckingSession.Mark(state: 0))
        XCTAssertEqual(LoomTextCheckingSession.Mark(state: 1), .spelling)
        XCTAssertEqual(LoomTextCheckingSession.Mark(state: 2), .grammar)
        XCTAssertEqual(LoomTextCheckingSession.Mark(state: 3), .spelling)
        XCTAssertNil(LoomTextCheckingSession.Mark(state: 4))
    }

    func testAMisspellingIsFoundAtTheCaretAndRightBeforeIt() {
        let word = NSRange(location: 4, length: 3)
        func find(_ index: Int, state: Int = 1, length: Int = 12) -> NSRange? {
            LoomTextCheckingSession.misspelling(at: index, length: length) { NSLocationInRange($0, word) ? (state, word) : nil }
        }
        XCTAssertNil(find(3))
        for index in 4...7 { XCTAssertEqual(find(index), word, "\(index)") }
        XCTAssertNil(find(8))
        XCTAssertNil(find(5, state: 2))
        XCTAssertEqual(find(7, length: 7), word)
        XCTAssertNil(find(0, length: 0))
        XCTAssertNil(find(-1))
    }

    func testTypingChecksTheParagraphUpToTheCaret() {
        let text = "one two\nthree 👍 four\n" as NSString
        XCTAssertNil(LoomTextCheckingSession.typedRange(in: text, caret: 0))
        XCTAssertEqual(LoomTextCheckingSession.typedRange(in: text, caret: 3), NSRange(location: 0, length: 3))
        XCTAssertEqual(LoomTextCheckingSession.typedRange(in: text, caret: 8), NSRange(location: 0, length: 8))
        XCTAssertEqual(LoomTextCheckingSession.typedRange(in: text, caret: 16), NSRange(location: 8, length: 8))
        XCTAssertEqual(LoomTextCheckingSession.typedRange(in: text, caret: text.length), NSRange(location: 8, length: text.length - 8))
        XCTAssertNil(LoomTextCheckingSession.typedRange(in: "", caret: 0))
    }

    func testAGuessAppliesOnlyWhileItsWordIsStillThere() {
        let choice = TextEditorSpellingChoice(range: NSRange(location: 4, length: 3), word: "teh", replacement: "the")
        XCTAssertTrue(choice.applies(to: "and teh end"))
        XCTAssertFalse(choice.applies(to: "and the end"))
        XCTAssertFalse(choice.applies(to: "and te"))
        XCTAssertFalse(choice.applies(to: ""))
    }
}
