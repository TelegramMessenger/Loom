import XCTest
@testable import LoomCore

final class ChartStackedSamplingTests: XCTestCase {
    private func series(_ values: [Double]) -> ChartSeries {
        ChartSeries(id: "", name: "", color: nil, darkColor: nil, values: values)
    }

    func testWeightedEnvelopeMatchesVisibleScaleAndKeepsSourceColumns() throws {
        let x = (0..<410).map { Double($0 * $0) }
        var a = [Double](repeating: 8, count: x.count)
        var b = [Double](repeating: 4, count: x.count)
        var hidden = [Double](repeating: 0, count: x.count)
        a[3] = 900
        a[13] = 20
        b[13] = 12
        a[17] = -1
        b[17] = 1
        hidden[19] = 1000
        b[405] = 900
        let data = ChartData(x: x, series: [series(a), series(hidden), series(b)])
        let weights = [0.5, 0.001, 1.0]
        let window = 4..<405
        let range = ChartMath.visibleYRange(data: data, type: .stackedArea, visible: [], weights: weights, window: window, dualAxis: false)
        let result = ChartMath.decimateStacked(x: x, series: data.series, weights: weights, window: window, maxBuckets: 16, normalized: false)
        XCTAssertEqual(result.bands.last?.max(), range.left.upperBound)
        XCTAssertEqual(result.bands.last?.min(), 1)
        XCTAssertEqual(result.xs.first, x[4])
        XCTAssertEqual(result.xs.last, x[404])
        XCTAssertEqual(result.bands[0], result.bands[1])
        for (col, coordinate) in result.xs.enumerated() {
            let i = try XCTUnwrap(x.firstIndex(of: coordinate))
            XCTAssertEqual(result.bands[0][col], max(0, a[i]) * 0.5)
            XCTAssertEqual(result.bands[2][col], max(0, a[i]) * 0.5 + b[i])
        }
    }

    func testPercentTracksInteriorBoundaryNotLargestRawTotal() {
        let x = (0..<401).map(Double.init)
        var a = [Double](repeating: 4, count: x.count)
        var b = [Double](repeating: 3, count: x.count)
        var c = [Double](repeating: 5, count: x.count)
        b[9] = 8
        c[9] = 0
        b[13] = 0
        c[13] = 8
        a[17] = 400
        b[17] = 300
        c[17] = 500
        let result = ChartMath.decimateStacked(x: x, series: [a, b, c].map(series), weights: [0.5], window: x.indices, maxBuckets: 17, normalized: true)
        XCTAssertEqual(result.xs.filter { $0 == 9 || $0 == 13 }, [9, 13])
        XCTAssertEqual(result.bands[1].max(), 100)
        XCTAssertEqual(result.bands[1].min(), 20)
        XCTAssertEqual(result.bands[2], [Double](repeating: 100, count: 17))
    }

    func testSingleSeriesPreservesZeroGapAndSpikeAtRepeatedTimes() {
        let x = [Double](repeating: 8, count: 301)
        var values = [Double](repeating: 3, count: x.count)
        values[11] = 90
        values[14] = -1
        for normalized in [false, true] {
            let result = ChartMath.decimateStacked(x: x, series: [series(values)], weights: [], window: x.indices, maxBuckets: 16, normalized: normalized)
            XCTAssertEqual(result.bands[0].min(), 0)
            XCTAssertEqual(result.bands[0].max(), normalized ? 100 : 90)
            if !normalized { XCTAssertEqual(result.bands[0].prefix(3), [3, 90, 0]) }
        }
    }

    func testFlatStackStillShowsChangesInComposition() {
        let x = (0..<401).map(Double.init)
        var a = [Double](repeating: 5, count: x.count)
        a[19] = 1
        a[22] = 9
        let rows = [series(a), series(a.map { 10 - $0 })]
        let result = ChartMath.decimateStacked(x: x, series: rows, weights: [], window: x.indices, maxBuckets: 16, normalized: false)
        XCTAssertEqual(result.bands[0].min(), 1)
        XCTAssertEqual(result.bands[0].max(), 9)
        XCTAssertEqual(result.bands[1], [Double](repeating: 10, count: 16))
    }

    func testEveryInteriorSampleCanSetTheEnvelope() {
        let x = (0..<137).map(Double.init)
        for budget in [16, 17, 26, 73] {
            for i in 1..<(x.count - 1) {
                var values = [Double](repeating: 4, count: x.count)
                values[i] = i.isMultiple(of: 2) ? 0 : 11
                let result = ChartMath.decimateStacked(x: x, series: [series(values)], weights: [0.5], window: x.indices, maxBuckets: budget, normalized: false)
                XCTAssertTrue(result.xs.contains(x[i]), "missing sample \(i) with budget \(budget)")
            }
        }
    }

    func testBudgetsPreserveOrderAndExactSparseOutput() {
        let x = (0..<135).map(Double.init)
        let rows = [series(x.map { $0.truncatingRemainder(dividingBy: 7) }), series(x)]
        for count in [1, 15, 16, 17, 18, 19, 34, 128] {
            let window = 3..<(count + 3)
            for budget in [Int.min, 16, 17, 18, 31, 32, Int.max] {
                let result = ChartMath.decimateStacked(x: x, series: rows, weights: [], window: window, maxBuckets: budget, normalized: false)
                XCTAssertEqual(result.xs.count, min(count, max(16, budget)))
                XCTAssertEqual(result.xs.first, x[3])
                XCTAssertEqual(result.xs.last, x[count + 2])
                XCTAssertTrue(zip(result.xs, result.xs.dropFirst()).allSatisfy(<))
                XCTAssertTrue(result.bands.allSatisfy { $0.count == result.xs.count })
                if count <= max(16, budget) { XCTAssertEqual(result.xs, Array(x[window])) }
            }
        }
    }
}
