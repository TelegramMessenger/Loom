import Foundation
@testable import LoomUI
import XCTest

final class RevealTextTests: XCTestCase {
    private final class Path {
        var rects: [CGRect] = []
    }

    private final class Backend: RevealTextBackend {
        var lines = [
            RevealTextLine(range: NSRange(location: 0, length: 4), origin: CGPoint(x: 3, y: 7), descent: 2, leading: 1),
            RevealTextLine(range: NSRange(location: 4, length: 3), origin: CGPoint(x: 10, y: 18), descent: 3, leading: 5),
            RevealTextLine(range: NSRange(location: 7, length: 3), origin: CGPoint(x: 4, y: 33), descent: 3, leading: 1)
        ]
        var measured: [Int] = []
        var selections: [NSRange] = []
        var copies = 0
        var copyFails = false
        var revealLineCount: Int { lines.count }
        func revealLine(_ i: Int) -> RevealTextLine { measured.append(i); return lines[i] }
        func revealWidth(_ i: Int, shown: NSRange) -> (x: CGFloat, width: RevealTextWidth) {
            selections.append(shown)
            return (lines[i].origin.x, i == 1 ? .spans([1...3, 10...16]) : .advance(CGFloat(shown.length) * 5))
        }

        func makeRevealPath() -> Path { Path() }
        func copyRevealPath(_ path: Path) -> Path? {
            copies += 1
            if copyFails { return nil }
            let copy = Path()
            copy.rects = path.rects
            return copy
        }
        func addRevealRect(_ rect: CGRect, to path: Path) { path.rects.append(rect) }
        func masks(_ counts: [Int]) -> [[CGRect]] {
            revealMasks(counts, origin: CGPoint(x: 5, y: 4), bounds: CGRect(x: 6, y: 9, width: 90, height: 50)).map(\.rects)
        }
    }

    private let first = CGRect(x: 0, y: 0, width: 90, height: 15)
    private let second = CGRect(x: 0, y: 15, width: 90, height: 15)
    private let third = CGRect(x: 0, y: 30, width: 90, height: 20)

    func testPartialLTRAndSeparateVisualRunsUseLineOriginsAndUTF16Ranges() {
        let backend = Backend()
        XCTAssertEqual(backend.masks([1, 4, 6, 10]), [
            [CGRect(x: 0, y: 0, width: 13, height: 15)], [first],
            [first, CGRect(x: 16, y: 15, width: 2, height: 15), CGRect(x: 25, y: 15, width: 6, height: 15)],
            [first, second, third]
        ])
        XCTAssertEqual(backend.selections, [NSRange(location: 0, length: 1), NSRange(location: 4, length: 2)])
        XCTAssertEqual(backend.measured, [0, 1, 2])
    }

    func testForwardReverseAndNonmonotoneCountsMatchIndependentMasks() {
        for counts in [[0, 1, 4, 6, 7, 9, 10], [10, 9, 7, 6, 4, 1, 0], [10, 7, 1, 8, 0, 7, -1]] {
            let backend = Backend()
            let masks = backend.masks(counts)
            XCTAssertEqual(masks, counts.map { Backend().masks([$0])[0] })
            XCTAssertEqual(backend.measured, [0, 1, 2])
            XCTAssertGreaterThan(backend.copies, 0)
        }
    }

    func testFailedPrefixCopyRebuildsTheMaskWithoutMeasuringLinesAgain() {
        let backend = Backend()
        backend.copyFails = true
        XCTAssertEqual(backend.masks([4, 7, 10]), [[first], [first, second], [first, second, third]])
        XCTAssertEqual(backend.measured, [0, 1, 2])
        XCTAssertGreaterThan(backend.copies, 0)
    }

    func testEmptyCountsNoLinesAndSingleLineBounds() {
        let backend = Backend()
        XCTAssertTrue(backend.masks([]).isEmpty)
        XCTAssertEqual(backend.masks([0, -4]), [[], []])
        XCTAssertTrue(backend.measured.isEmpty)
        backend.lines = []
        XCTAssertEqual(backend.masks([9]), [[]])
        backend.lines = [RevealTextLine(range: NSRange(location: 0, length: 4), origin: CGPoint(x: -20, y: 2), descent: 4, leading: 12)]
        XCTAssertEqual(backend.masks([1, 4, 99]), [
            [CGRect(x: 0, y: 0, width: 0, height: 50)],
            [CGRect(x: 0, y: 0, width: 90, height: 50)],
            [CGRect(x: 0, y: 0, width: 90, height: 50)]
        ])
        XCTAssertEqual(backend.copies, 0)
    }
}
