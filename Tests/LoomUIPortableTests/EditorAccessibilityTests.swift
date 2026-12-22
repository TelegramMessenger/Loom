import Foundation
@testable import LoomUI
import XCTest

final class EditorAccessibilityTests: XCTestCase {
    private let missing = NSRange(location: NSNotFound, length: 0)

    private func snapshot(_ value: String, _ lines: [NSRange] = []) -> LoomEditorAccessibility {
        LoomEditorAccessibility(label: nil, placeholder: nil, value: value, selection: NSRange(location: 0, length: 0), selectedText: "", lines: lines)
    }

    func testVisibleRangeCountsUTF16CodeUnits() {
        let empty = snapshot("")
        XCTAssertEqual(empty.characterCount, 0)
        XCTAssertEqual(empty.visibleCharacterRange, NSRange(location: 0, length: 0))
        let text = snapshot("e\u{301}👩‍💻\nnext")
        XCTAssertEqual(text.characterCount, 12)
        XCTAssertEqual(text.visibleCharacterRange, NSRange(location: 0, length: 12))
    }

    func testLineQueriesUseTheLastMatchingReportedStart() {
        let lines = [NSRange(location: 0, length: 2), NSRange(location: 2, length: 0), NSRange(location: 2, length: 1), NSRange(location: 3, length: 0)]
        let text = snapshot("ab\n", lines)
        XCTAssertEqual(text.line(for: -1), 0)
        XCTAssertEqual(text.line(for: 1), 0)
        XCTAssertEqual(text.line(for: 2), 2)
        XCTAssertEqual(text.line(for: 3), 3)
        XCTAssertEqual(text.line(for: 100), 3)
        XCTAssertEqual(text.range(forLine: 1), lines[1])
        XCTAssertEqual(text.range(forLine: 3), lines[3])
        XCTAssertEqual(text.range(forLine: -1), missing)
        XCTAssertEqual(text.range(forLine: 4), missing)
        XCTAssertEqual(snapshot("").line(for: 0), 0)
        XCTAssertEqual(snapshot("").range(forLine: 0), missing)
    }

    func testSubstringValidatesBothBoundsWithoutAddingUncheckedOffsets() {
        let text = snapshot("e\u{301}👩‍💻\nnext")
        XCTAssertEqual(text.string(for: NSRange(location: 2, length: 5)), "👩‍💻")
        XCTAssertEqual(text.string(for: NSRange(location: 7, length: 5)), "\nnext")
        XCTAssertEqual(text.string(for: NSRange(location: 12, length: 0)), "")
        for range in [missing, NSRange(location: -1, length: 1), NSRange(location: 0, length: -1), NSRange(location: 12, length: 1), NSRange(location: 2, length: Int.max)] {
            XCTAssertNil(text.string(for: range))
        }
        XCTAssertEqual(snapshot("").string(for: NSRange(location: 0, length: 0)), "")
    }

    func testCharacterRangeReturnsWholeComposedSequenceOrNotFound() {
        let text = snapshot("e\u{301}👩‍💻\nnext")
        XCTAssertEqual(text.characterRange(at: 1), NSRange(location: 0, length: 2))
        XCTAssertEqual(text.characterRange(at: 3), NSRange(location: 2, length: 5))
        XCTAssertEqual(text.characterRange(at: 7), NSRange(location: 7, length: 1))
        for index in [-1, 12, NSNotFound] { XCTAssertEqual(text.characterRange(at: index), missing) }
        XCTAssertEqual(snapshot("").characterRange(at: 0), missing)
    }
}
