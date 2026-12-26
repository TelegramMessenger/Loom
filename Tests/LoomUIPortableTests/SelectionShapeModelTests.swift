import XCTest
import LoomCore
@testable import LoomUI

final class SelectionShapeModelTests: XCTestCase {
    func testRadiusIsCappedAndRejectsInvalidLineHeights() {
        XCTAssertEqual(LoomSelectionShapeModel.radius(lineHeight: 20), 5)
        XCTAssertEqual(LoomSelectionShapeModel.radius(lineHeight: 3), 0.75)
        XCTAssertEqual(LoomSelectionShapeModel.radius(lineHeight: 0), 0)
        XCTAssertEqual(LoomSelectionShapeModel.radius(lineHeight: .nan), 0)
    }

    func testOverlappingRowsShareOneGroupAtTheirMiddleEdge() {
        let groups = LoomSelectionShapeModel.groups([
            CGRect(x: 0, y: 0, width: 100, height: 10),
            CGRect(x: 10, y: 8, width: 50, height: 10),
        ])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].count, 2)
        XCTAssertEqual(groups[0][0].maxY, 9)
        XCTAssertEqual(groups[0][1].minY, 9)
        XCTAssertEqual(groups[0][1].maxY, 18)
    }

    func testSeparatedRowsStayInDifferentGroups() {
        let groups = LoomSelectionShapeModel.groups([
            CGRect(x: 0, y: 0, width: 100, height: 10),
            CGRect(x: 10, y: 30, width: 50, height: 10),
        ])
        XCTAssertEqual(groups.count, 2)
    }

    func testLineRectsJoinNearlyMatchingWidths() {
        let lines = [
            (frame: CGRect(x: 0, y: 0, width: 50, height: 10), flush: CGFloat(0)),
            (frame: CGRect(x: 0, y: 12, width: 46, height: 10), flush: CGFloat(0)),
        ]
        let rects = LoomSelectionShapeModel.lineRects(lines, width: 100, join: 10)
        XCTAssertEqual(rects.map(\.width), [50, 50])
    }

    func testCenteredLineRectsUseTheirOwnWidthAndPadding() {
        let lines = [(frame: CGRect(x: 20, y: 3, width: 40, height: 10), flush: CGFloat(0.5))]
        let rects = LoomSelectionShapeModel.lineRects(lines, width: 100, join: 10, padding: (5, 2, 1))
        XCTAssertEqual(rects, [CGRect(x: 30, y: 1, width: 60, height: 13)])
    }
}
