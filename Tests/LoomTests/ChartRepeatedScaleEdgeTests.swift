import XCTest
@testable import LoomCore

final class ChartRepeatedScaleEdgeTests: XCTestCase {
    func testRepeatedEndpointsContributeToTheYRange() {
        let x: [Double] = [0, 0, 1, 2, 2]
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [90, 2, 3, 4, -10])
        let data = ChartData(x: x, series: [series])
        let window = ChartMath.verticalScaleWindow(x: x, range: 0...1)
        XCTAssertEqual(window, 0..<5)
        let limits = ChartMath.visibleYRange(data: data, type: .line, visible: [true], window: window, dualAxis: false)
        XCTAssertEqual(limits.left, -10.0...90.0)
    }

    func testRepeatedInteriorEdgesAndFlatDomain() {
        let x: [Double] = [0, 1, 1, 2, 3, 3, 4]
        XCTAssertEqual(ChartMath.verticalScaleWindow(x: x, range: 0.25...0.75), 1..<6)
        XCTAssertEqual(ChartMath.verticalScaleWindow(x: x, range: 0.375...0.625), 2..<5)
        XCTAssertEqual(ChartMath.verticalScaleWindow(x: [7, 7, 7], range: 0...1), 0..<3)
    }
}
