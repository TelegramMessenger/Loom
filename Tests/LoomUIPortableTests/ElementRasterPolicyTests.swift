import XCTest
@testable import LoomUI

final class ElementRasterPolicyTests: XCTestCase {
    func testFitsLimitAndOverflowProtection() {
        XCTAssertTrue(LoomRasterPolicy.fitsLimit(pixelWidth: 100, pixelHeight: 200, limit: 20_000))
        XCTAssertFalse(LoomRasterPolicy.fitsLimit(pixelWidth: 100, pixelHeight: 201, limit: 20_000))
        XCTAssertFalse(LoomRasterPolicy.fitsLimit(pixelWidth: 0, pixelHeight: 10, limit: 100))
        XCTAssertFalse(LoomRasterPolicy.fitsLimit(pixelWidth: 10, pixelHeight: -1, limit: 100))
        XCTAssertFalse(LoomRasterPolicy.fitsLimit(pixelWidth: Int.max, pixelHeight: 2, limit: Int.max))
    }

    func testCaptureRect() {
        XCTAssertEqual(LoomRasterPolicy.captureRect(pixelWidth: 64, pixelHeight: 32, limit: 2048), CGRect(x: 0, y: 0, width: 64, height: 32))
        XCTAssertNil(LoomRasterPolicy.captureRect(pixelWidth: 64, pixelHeight: 33, limit: 2048))
    }
}
