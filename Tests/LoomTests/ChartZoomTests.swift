import LoomCore
import XCTest

final class ChartZoomTests: XCTestCase {
    private let data = ChartData(x: (0..<10).map { Double(100 + $0 * 2) }, series: [
        ChartSeries(id: "a", name: "First", color: ColorRef(string: "#ABCDEF"), darkColor: nil, values: (0..<10).map(Double.init)),
        ChartSeries(id: "b", name: "Second", color: nil, darkColor: ColorRef(string: "#654321"), values: (10..<20).map(Double.init))
    ])

    func testOnlyCartesianSamplesCanRequestExternalZoom() {
        var options = ChartOptions()
        XCTAssertEqual(data.zoomAction(at: 1, type: .line, options: options), .none)
        options.zoomable = true
        XCTAssertEqual(data.zoomAction(at: 1, type: .pie, options: options), .none)
        XCTAssertEqual(data.zoomAction(at: 1, type: .step, options: options), .zoom(x: 102, index: 1))
        XCTAssertEqual(data.zoomAction(at: 1, type: .percent, options: options), .zoom(x: 102, index: 1))
        options.zoomed = true
        XCTAssertEqual(data.zoomAction(at: 1, type: .step, options: options), .none)
    }

    func testPieZoomKeepsTheSelectedDayAndSeriesAtBothEdgesAndInTheMiddle() {
        var options = ChartOptions()
        options.zoomable = true
        options.zoomToPie = true
        for (index, window, page) in [(0, 0..<7, 0), (5, 2..<9, 3), (9, 3..<10, 6)] {
            guard case let .pie(detail, range) = data.zoomAction(at: index, type: .percent, options: options) else {
                return XCTFail("Expected built-in zoom at sample \(index)")
            }
            XCTAssertEqual(detail.x, Array(data.x[window]))
            XCTAssertEqual(range, (Double(page) / 7)...(Double(page + 1) / 7))
            XCTAssertEqual(detail.series.count, data.series.count)
            for (actual, original) in zip(detail.series, data.series) {
                XCTAssertEqual(actual, ChartSeries(id: original.id, name: original.name, color: original.color,
                                                   darkColor: original.darkColor, values: Array(original.values[window])))
            }
        }
    }

    func testMissingSamplesAndIncompleteSeriesDoNotProduceDetail() {
        var options = ChartOptions()
        options.zoomToPie = true
        for index: Int? in [nil, -1, data.count] {
            XCTAssertEqual(data.zoomAction(at: index, type: .percent, options: options), .none)
        }
        let incomplete = ChartData(x: data.x + [120], series: data.series)
        XCTAssertEqual(incomplete.zoomAction(at: 10, type: .percent, options: options), .none)
    }
}
