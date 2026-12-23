import LoomCore
import XCTest

final class SearchFieldIconTests: XCTestCase {
    func testTheHandleLeavesTheMagnifiersRing() throws {
        let icon = LoomSearchFieldIcon.magnifier, handle = try XCTUnwrap(icon.lines.first)
        XCTAssertEqual(icon.lines.count, 1)
        XCTAssertFalse(icon.isSolid)
        XCTAssertEqual(icon.circle, CGRect(x: 4, y: 4, width: 9, height: 9))
        let start = hypot(handle.start.x - 8.5, handle.start.y - 8.5), end = hypot(handle.end.x - 8.5, handle.end.y - 8.5)
        XCTAssertLessThan(start, 4.5)
        XCTAssertGreaterThan(end, 4.5)
        XCTAssertGreaterThan(handle.end.y, handle.start.y)
    }

    func testTheCrossIsCentredInTheClearButton() {
        let icon = LoomSearchFieldIcon.clear
        XCTAssertTrue(icon.isSolid)
        XCTAssertEqual(icon.circle, CGRect(x: 1, y: 1, width: 14, height: 14))
        XCTAssertEqual(icon.lines.count, 2)
        for line in icon.lines {
            XCTAssertEqual(line.start.x + line.end.x, icon.side)
            XCTAssertEqual(line.start.y + line.end.y, icon.side)
            XCTAssertEqual(hypot(line.end.x - line.start.x, line.end.y - line.start.y), 5 * sqrt(2), accuracy: 0.0001)
        }
    }

    func testFlippingKeepsTheCircleAndTurnsTheHandle() {
        let icon = LoomSearchFieldIcon.magnifier.flipped
        XCTAssertEqual(icon.circle, CGRect(x: 4, y: 7, width: 9, height: 9))
        XCTAssertEqual(icon.lines, [LoomSearchFieldIcon.Line(from: CGPoint(x: 11.5, y: 8.5), to: CGPoint(x: 15.5, y: 4.5))])
        XCTAssertEqual(icon.flipped, .magnifier)
    }
}
