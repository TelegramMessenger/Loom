import LoomGeometry
@testable import LoomUI
import XCTest

final class StrikeSpanTests: XCTestCase {
    func testAStrikeCoversWholePixels() {
        let span = StrikeSpan(start: 10.6, end: 24.2, lineEnd: 40, lineWidth: 40)
        XCTAssertEqual(span.rect(origin: CGPoint(x: 5, y: 20), capHeight: 8), CGRect(x: 15, y: 16, width: 15, height: 1))
    }

    func testARightToLeftRunIsDrawnFromItsLeftEdge() {
        let span = StrikeSpan(start: 30, end: 12, lineEnd: 0, lineWidth: 40)
        XCTAssertEqual(span.rect(origin: .zero, capHeight: 0), CGRect(x: 12, y: 0, width: 18, height: 1))
    }

    func testARunThatEndsWithTheLineReachesItsWidth() {
        let reached = StrikeSpan(start: 12, end: 0, lineEnd: 39.5, lineWidth: 39.5)
        XCTAssertEqual(reached.end, 40)
        let rightToLeft = StrikeSpan(start: 12, end: 0, lineEnd: 0, lineWidth: 39.5)
        XCTAssertEqual(rightToLeft.end, 0)
    }
}
