import XCTest
@testable import LoomUI

final class SearchFieldGeometryTests: XCTestCase {
    func testABareFieldHasNoBorder() {
        XCTAssertEqual(LoomSearchFieldGeometry.borderWidth(isBare: true, width: 2), 0)
        XCTAssertEqual(LoomSearchFieldGeometry.borderWidth(isBare: false, width: 2), 2)
    }

    func testGlyphMetricsScalingAndFloor() {
        let clear = LoomSearchFieldGeometry.glyphMetrics(.clear, scale: 2)
        XCTAssertEqual(clear.factor, 2)
        XCTAssertEqual(clear.pixelSide, 32)

        let search = LoomSearchFieldGeometry.glyphMetrics(.magnifier, scale: 0.5)
        XCTAssertEqual(search.factor, 1)
        XCTAssertEqual(search.pixelSide, 20)
    }
}
