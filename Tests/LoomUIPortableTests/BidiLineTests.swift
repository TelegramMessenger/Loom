import LoomCore
import XCTest
@testable import LoomUI

final class BidiLineTests: XCTestCase {
    private let text: NSString = "ab\u{05D0}\u{05D1}cd"
    private let carets: [CGFloat] = [0, 10, 40, 30, 40, 50, 60]

    private func line(rightToLeftBase: Bool = false, full: NSRange = NSRange(location: 0, length: 6)) -> LoomBidiLine {
        LoomBidiLine(range: NSRange(location: 0, length: 6), full: full, rightToLeftBase: rightToLeftBase, rightToLeftRuns: [NSRange(location: 2, length: 2)]) { self.carets[$0] }
    }

    private func frame(_ range: NSRange) -> CGRect? {
        let left: [CGFloat] = [0, 10, 30, 20, 40, 50]
        return CGRect(x: left[range.location], y: 0, width: 10, height: 10)
    }

    private func index(at x: CGFloat, in line: LoomBidiLine) -> Int? {
        line.index(at: x, from: 0, to: 60, text: text, frame: frame)
    }

    func testAClickInARightToLeftRunPicksTheMirroredEdge() {
        XCTAssertEqual(index(at: 2, in: line()), 0)
        XCTAssertEqual(index(at: 8, in: line()), 1)
        XCTAssertEqual(index(at: 22, in: line()), 4)
        XCTAssertEqual(index(at: 28, in: line()), 3)
        XCTAssertEqual(index(at: 38, in: line()), 2)
    }

    func testAClickOutsideTheLineFollowsTheParagraphDirection() {
        XCTAssertEqual(index(at: 70, in: line()), 6)
        XCTAssertEqual(index(at: -5, in: line()), 0)
        XCTAssertEqual(index(at: 70, in: line(rightToLeftBase: true)), 0)
        XCTAssertEqual(index(at: -5, in: line(rightToLeftBase: true)), 6)
    }

    func testAClickBetweenGlyphsPicksTheNearestEdge() {
        let found = line().index(at: 25, from: 0, to: 60, text: text) { $0.location < 2 ? self.frame($0) : $0.location == 4 ? CGRect(x: 28, y: 0, width: 10, height: 10) : nil }
        XCTAssertEqual(found, 4)
    }

    func testArrowsMoveByWhatIsShown() {
        XCTAssertEqual(line().target(from: 3, right: true, text: text).index, 2)
        XCTAssertEqual(line().target(from: 3, right: false, text: text).index, 1)
        XCTAssertEqual(line().target(from: 1, right: true, text: text).index, 3)
    }

    func testArrowsLeaveTheLineAtItsEnds() {
        let second = NSRange(location: 1, length: 5)
        func target(right: Bool, from head: Int, rightToLeftBase: Bool = false, full: NSRange, text: NSString) -> [Int] {
            let target = line(rightToLeftBase: rightToLeftBase, full: full).target(from: head, right: right, text: text)
            return [target.index, target.upstream ? 1 : 0]
        }
        XCTAssertEqual(target(right: true, from: 6, full: NSRange(location: 0, length: 6), text: text), [6, 0])
        XCTAssertEqual(target(right: false, from: 0, full: NSRange(location: 0, length: 6), text: text), [0, 0])
        XCTAssertEqual(target(right: false, from: 0, full: second, text: text), [1, 1])
        XCTAssertEqual(target(right: false, from: 0, full: second, text: "\nb\u{05D0}\u{05D1}cd"), [0, 0])
        XCTAssertEqual(target(right: false, from: 0, rightToLeftBase: true, full: NSRange(location: 0, length: 6), text: text), [6, 0])
    }

    func testRightToLeftScalars() {
        XCTAssertTrue(LoomTextDirection.startsRightToLeft("\u{05D0}"))
        XCTAssertTrue(LoomTextDirection.startsRightToLeft("\u{0627}"))
        XCTAssertFalse(LoomTextDirection.startsRightToLeft("a"))
        XCTAssertFalse(LoomTextDirection.startsRightToLeft("Я"))
    }
}
