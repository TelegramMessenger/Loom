import Foundation
@testable import LoomTools
import XCTest

final class LineOffsetIndexTests: XCTestCase {
    private func index(_ text: String) -> LineOffsetIndex {
        var index = LineOffsetIndex()
        index.rebuild(text)
        return index
    }

    func testLinesAndColumnsCountUTF16Units() {
        let lines = index("a🐈\r\nbc\n")
        XCTAssertEqual(lines.starts, [0, 5, 8])
        XCTAssertTrue(lines.mayContainNonASCII)
        for (offset, line, column) in [(-3, 1, 1), (0, 1, 1), (4, 1, 5), (5, 2, 1), (7, 2, 3), (8, 3, 1)] {
            XCTAssertEqual(lines.lineAndColumn(forOffset: offset).line, line, "\(offset)")
            XCTAssertEqual(lines.lineAndColumn(forOffset: offset).column, column, "\(offset)")
        }
        XCTAssertEqual(lines.line(forOffset: 100), 3)
        XCTAssertEqual([0, 1, 2, 3, 9].map(lines.offset(forLine:)), [0, 0, 5, 8, 8])
        XCTAssertEqual(index("").lineCount, 1)
        XCTAssertFalse(index("abc").mayContainNonASCII)
    }

    func testAnEditInsideALineMatchesAFullRebuild() {
        let source = "first\r\nsecond 🐈\n\nlast"
        let text = source as NSString
        for start in 0...text.length {
            for length in 0...min(3, text.length - start) {
                let ends = [start, start + length].map { String.Index(utf16Offset: $0, in: source) }
                guard ends.allSatisfy({ $0.samePosition(in: source.unicodeScalars) != nil }) else { continue }
                let range = NSRange(location: start, length: length)
                for replacement in ["", "x", "é🌿"] {
                    let edited = text.replacingCharacters(in: range, with: replacement)
                    var lines = index(source)
                    let applied = lines.applyEdit(range: range, replacement: replacement, newLength: text.length - length + replacement.utf16.count)
                    XCTAssertEqual(applied, !text.substring(with: range).utf16.contains(10), "\(range)")
                    guard applied else { continue }
                    XCTAssertEqual(lines.starts, index(edited).starts, "\(range) \(replacement)")
                    XCTAssertEqual(lines.totalLength, edited.utf16.count)
                }
            }
        }
    }

    func testAnEditThatChangesLinesOrTheLengthIsRefused() {
        var lines = index("ab\ncd")
        XCTAssertFalse(lines.applyEdit(range: NSRange(location: 1, length: 0), replacement: "\n", newLength: 6))
        XCTAssertFalse(lines.applyEdit(range: NSRange(location: 1, length: 2), replacement: "", newLength: 3))
        XCTAssertFalse(lines.applyEdit(range: NSRange(location: 1, length: 0), replacement: "x", newLength: 9))
        XCTAssertEqual(lines.starts, [0, 3])
        XCTAssertEqual(lines.totalLength, 5)
    }
}
