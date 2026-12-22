import XCTest
@testable import LoomCore

final class ChartIrregularBucketHitTests: XCTestCase {
    private func hit(_ position: Double, range: ClosedRange<Double> = 0...1) throws -> ChartHitResult {
        try XCTUnwrap(ChartMath.hitTestCartesian(x: [10, 20, 100], range: range, normalizedX: position, stepInterval: 10, stepMidpointOffset: true, leadingInterval: 10))
    }

    func testWideBucketHasOneSelectionAndOneAnchor() throws {
        for position in [0.3, 0.6, 0.99] {
            let result = try hit(position)
            XCTAssertEqual(result.index, 2)
            XCTAssertEqual(result.x, 100)
            XCTAssertEqual(result.normalizedX, 0.6, accuracy: 1e-12)
        }
    }

    func testZoomUsesTheVisibleCoordinateSystem() throws {
        let result = try hit(0.1, range: 0.2...1)
        XCTAssertEqual(result.index, 2)
        XCTAssertEqual(result.normalizedX, 0.5, accuracy: 1e-12)
    }

    func testLeadingBucketAndSharedEdge() throws {
        XCTAssertEqual(try hit(0).normalizedX, 0.05, accuracy: 1e-12)
        XCTAssertEqual(try hit(0.2).index, 1)
        let line = ChartMath.hitTestCartesian(x: [10, 20, 100], range: 0...1, normalizedX: 0.2, stepInterval: 10, stepMidpointOffset: false)
        XCTAssertEqual(line?.index, 1)
    }
}
