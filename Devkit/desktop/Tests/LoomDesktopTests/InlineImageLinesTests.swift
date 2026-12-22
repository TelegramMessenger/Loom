import XCTest
@testable import LoomDesktop

final class InlineImageLinesTests: XCTestCase {
    struct Fragment: Equatable {
        let name: String
        let line: Int
        let bytes: Range<Int>
        let end: Int
    }

    func testUTF8AttachmentsAtWrapsAndEmptyLines() {
        let lines = [0..<1, 1..<5, 6..<6, 7..<12, 13..<14]
        let marks = [
            Mark(start: 0, end: 1, link: "not an image"),
            Mark(start: 1, end: 5, image: "emoji"),
            Mark(start: 5, end: 7, image: "between lines"),
            Mark(start: 7, end: 11, image: "fallback"),
            Mark(start: 11, end: 14, image: "crosses a line"),
            Mark(start: 14, end: 14, image: "empty"),
            Mark(start: 16, end: 18, image: "beyond truncation"),
        ]
        var got = [Fragment]()
        Mark.imageFragments(marks, lines: lines.count, bounds: { lines[$0] }) {
            got.append(Fragment(name: $0, line: $1, bytes: $2, end: $3))
        }
        XCTAssertEqual(got, [Fragment(name: "emoji", line: 1, bytes: 1..<5, end: 5),
                             Fragment(name: "fallback", line: 3, bytes: 7..<11, end: 12),
                             Fragment(name: "crosses a line", line: 3, bytes: 11..<12, end: 12)])
    }

    func testLongParagraphReadsEachLineBoundsAtMostOnce() {
        let lines = 64
        let marks = (0..<lines * 4).map { Mark(start: 2 * $0, end: 2 * $0 + 2, image: String($0)) }
        var probes = 0, names = [String]()
        Mark.imageFragments(marks, lines: lines, bounds: { line in
            probes += 1
            return (8 * line)..<(8 * line + 8)
        }) { name, line, bytes, end in
            XCTAssertEqual(line, names.count / 4)
            XCTAssertEqual(bytes, (2 * names.count)..<(2 * names.count + 2))
            XCTAssertEqual(end, 8 * line + 8)
            names.append(name)
        }
        XCTAssertEqual(names, marks.compactMap(\.image))
        XCTAssertLessThanOrEqual(probes, lines)
    }

    func testOrderedMarksMatchAllLineScanAcrossGaps() {
        var seed: UInt64 = 314159
        func next(_ bound: Int) -> Int {
            seed = 6364136223846793005 &* seed &+ 1
            return Int(seed >> 32) % bound
        }
        for _ in 0..<512 {
            var lines = [Range<Int>](), marks = [Mark]()
            var offset = 0
            for _ in 0..<next(15) {
                offset += next(4)
                let end = offset + next(10)
                lines.append(offset..<end)
                offset = end
            }
            offset = 0
            for i in 0..<next(40) {
                offset += next(3)
                let end = offset + next(7)
                marks.append(Mark(start: offset, end: end, image: next(3) == 0 ? nil : String(i)))
                offset = end
            }
            let expected: [Fragment] = marks.compactMap { mark in
                guard let name = mark.image else { return nil }
                for (line, range) in lines.enumerated() {
                    let a = max(mark.start, range.lowerBound), b = min(mark.end, range.upperBound)
                    if a < b { return Fragment(name: name, line: line, bytes: a..<b, end: range.upperBound) }
                }
                return nil
            }
            var actual = [Fragment](), probes = 0
            Mark.imageFragments(marks, lines: lines.count, bounds: { probes += 1; return lines[$0] }) {
                actual.append(Fragment(name: $0, line: $1, bytes: $2, end: $3))
            }
            XCTAssertEqual(actual, expected)
            XCTAssertLessThanOrEqual(probes, lines.count)
        }
    }
}
