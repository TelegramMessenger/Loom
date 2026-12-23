import XCTest
@testable import LoomUI

final class SymbolSizesTests: XCTestCase {
    func testSymbolSizesAreMeasuredOnceForEachNameSizeAndWeight() {
        let sizes = LoomSymbolSizes()
        var measured = 0
        func size(_ name: String, _ points: CGFloat, _ weight: String) -> CGSize? {
            sizes.size(name: name, size: points, weight: weight) {
                measured += 1
                return CGSize(width: measured, height: 1)
            }
        }
        XCTAssertEqual(size("star", 16, "regular")?.width, 1)
        XCTAssertEqual(size("star", 16, "regular")?.width, 1)
        XCTAssertEqual(size("star", 16, "bold")?.width, 2)
        XCTAssertEqual(size("star", 20, "regular")?.width, 3)
        XCTAssertEqual(size("moon", 16, "regular")?.width, 4)
        XCTAssertEqual(size("star", 16, "regular")?.width, 1)
    }

    func testSymbolSizesSkipEmptyMeasurementsAndStartOverAtTheLimit() {
        let sizes = LoomSymbolSizes(limit: 2)
        var measured = 0
        func size(_ name: String, _ result: CGSize?) -> CGSize? {
            sizes.size(name: name, size: 16, weight: "regular") {
                measured += 1
                return result
            }
        }
        let shown = CGSize(width: 10, height: 12)
        XCTAssertNil(size("a", nil))
        XCTAssertNil(size("a", CGSize(width: 0, height: 12)))
        XCTAssertNil(size("a", CGSize(width: 10, height: 0)))
        XCTAssertEqual(size("a", shown), shown)
        XCTAssertEqual(size("b", shown), shown)
        XCTAssertEqual(size("a", nil), shown)
        XCTAssertEqual(measured, 5)
        XCTAssertEqual(size("c", shown), shown)
        XCTAssertNil(size("a", nil))
        XCTAssertEqual(size("c", nil), shown)
        XCTAssertEqual(measured, 7)
    }
}
