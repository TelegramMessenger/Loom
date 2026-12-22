import XCTest
@testable import LoomCore

final class ChartBarWindowEndTests: XCTestCase {
    func testFinalPeakSurvivesFractionalStride() throws {
        let x = (0..<15).map(Double.init)
        var values = [Double](repeating: 1, count: x.count)
        values[14] = 90
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: values)
        let bars = ChartMath.decimateBars(x: x, series: [series], weights: [0.5], window: 0..<15, maxBuckets: 11, stepInterval: 1)
        XCTAssertEqual(bars.count, 11)
        let last = try XCTUnwrap(bars.last)
        XCTAssertEqual(last, ChartBarBucket(x: 14, width: 2, index: 14, values: [45]))
    }

    func testOffsetWindowStopsBeforeLargerOffscreenPeak() throws {
        let x = (0..<19).map { Double($0 * 2) }
        var values = [Double](repeating: 1, count: x.count)
        values[16] = 20
        values[17] = 100
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: values)
        let bars = ChartMath.decimateBars(x: x, series: [series], weights: [1], window: 2..<17, maxBuckets: 11, stepInterval: 2)
        let last = try XCTUnwrap(bars.last)
        XCTAssertEqual(last, ChartBarBucket(x: 32, width: 4, index: 16, values: [20]))
    }
}
