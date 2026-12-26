import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class ChartPlotStepTests: XCTestCase {
    private struct Input {
        var data = ChartPlotStepTests.data([1, 2, 3])
        var type = ChartType.line
        var options = ChartOptions()
        var plotRect = CGRect(x: 16, y: 40, width: 300, height: 150)
        var scale: CGFloat = 2
        var viewport = ChartPlotViewport(range: 0...1, left: 0...10, right: nil, leftTicks: [], rightTicks: [])
        var motion = ChartPlotStepTests.motion([true, true])
        var hovered: Int?
        var theme = 1
    }

    private static func data(_ values: [Double], series: Int = 2) -> ChartData {
        ChartData(x: values.indices.map { Double($0) }, series: (0..<series).map {
            ChartSeries(id: "\($0)", name: "\($0)", color: nil, darkColor: nil, values: values)
        })
    }

    private static func motion(_ visible: [Bool], hoveredSlice: Int? = nil) -> ChartMotion {
        var motion = ChartMotion()
        motion.aimWeights(visible: visible)
        motion.snapPie(to: ChartMotion.PieHover(sliceCount: 2, slice: hoveredSlice))
        return motion
    }

    private func step(_ key: inout ChartPlotKey?, _ input: Input) -> ChartPlotStep {
        ChartPlotStep(replacing: &key, data: input.data, type: input.type, options: input.options, plotRect: input.plotRect, scale: input.scale,
                      viewport: input.viewport, motion: input.motion, hoveredIndex: input.hovered, themeIdentity: input.theme)
    }

    private func name(_ step: ChartPlotStep) -> String {
        switch step {
        case .keep: return "keep"
        case .clear: return "clear"
        case .pie: return "pie"
        case .series: return "series"
        }
    }

    func testAChangeOfTheInputDrawsThePlotOnceMore() {
        var key: ChartPlotKey?, input = Input()
        XCTAssertEqual(name(step(&key, input)), "series")
        XCTAssertEqual(name(step(&key, input)), "keep")
        let changes: [(inout Input) -> Void] = [
            { $0.plotRect.size.height = 151 }, { $0.scale = 1 }, { $0.type = .area }, { $0.options.dualAxis = true }, { $0.options.style = .classic },
            { $0.viewport = ChartPlotViewport(range: 0...0.5, left: 0...10, right: nil, leftTicks: [], rightTicks: []) },
            { $0.viewport = ChartPlotViewport(range: 0...0.5, left: 0...9, right: nil, leftTicks: [], rightTicks: []) },
            { $0.viewport = ChartPlotViewport(range: 0...0.5, left: 0...9, right: 0...4, leftTicks: [], rightTicks: []) },
            { $0.motion = ChartPlotStepTests.motion([true, false]) }, { $0.motion = ChartPlotStepTests.motion([true, false], hoveredSlice: 1) },
            { $0.theme = 2 }, { $0.data = ChartPlotStepTests.data([1, 2, 3, 4]) }, { $0.data = ChartPlotStepTests.data([1, 2, 3, 4], series: 3) },
        ]
        for (index, change) in changes.enumerated() {
            change(&input)
            XCTAssertEqual(name(step(&key, input)), "series", "change \(index)")
            XCTAssertEqual(name(step(&key, input)), "keep", "change \(index)")
        }
    }

    func testMovingTheChartOrItsTicksKeepsThePlot() {
        var key: ChartPlotKey?, input = Input()
        _ = step(&key, input)
        input.plotRect.origin = CGPoint(x: 0, y: 12)
        input.viewport = ChartPlotViewport(range: 0...1, left: 0...10, right: nil, leftTicks: [ChartYTick(value: 5, normalizedY: 0.5, label: "5")], rightTicks: [])
        XCTAssertEqual(name(step(&key, input)), "keep")
    }

    func testOnlyBarsFollowThePointer() {
        for type in ChartType.allCases {
            var key: ChartPlotKey?, input = Input()
            input.type = type
            _ = step(&key, input)
            input.hovered = 1
            let next = step(&key, input)
            guard type == .bars || type == .stackedBars else {
                XCTAssertEqual(name(next), "keep", type.rawValue)
                continue
            }
            guard case let .series(request) = next else { return XCTFail(type.rawValue) }
            XCTAssertEqual(request.drawing.hoveredIndex, 1)
        }
    }

    func testAnEmptyOrFlatPlotIsClearedAndForgotten() {
        var key: ChartPlotKey?
        for change: (inout Input) -> Void in [{ $0.data = .empty }, { $0.plotRect.size.width = 1 }, { $0.plotRect.size.height = 1 }] {
            _ = step(&key, Input())
            var input = Input()
            change(&input)
            XCTAssertEqual(name(step(&key, input)), "clear")
            XCTAssertNil(key)
            XCTAssertEqual(name(step(&key, input)), "clear")
            XCTAssertEqual(name(step(&key, Input())), "series")
        }
        var small = Input()
        small.plotRect.size = CGSize(width: 1.5, height: 1.5)
        XCTAssertEqual(name(step(&key, small)), "series")
    }

    func testAPieIsDrawnAgainWhenASlicePops() {
        var key: ChartPlotKey?, input = Input()
        input.type = .pie
        XCTAssertEqual(name(step(&key, input)), "pie")
        XCTAssertEqual(name(step(&key, input)), "keep")
        input.motion = Self.motion([true, true], hoveredSlice: 1)
        XCTAssertEqual(name(step(&key, input)), "pie")
        input.data = .empty
        XCTAssertEqual(name(step(&key, input)), "clear")
    }

    func testAFadingSeriesIsDrawnWithTheWeightOnScreen() {
        var key: ChartPlotKey?, input = Input()
        _ = step(&key, input)
        input.motion.aimWeights(visible: [true, false])
        XCTAssertEqual(name(step(&key, input)), "keep")
        input.motion.advance(by: 0.016, toward: 0...1, pie: nil)
        guard case let .series(request) = step(&key, input) else { return XCTFail("expected a plot") }
        XCTAssertEqual(request.drawing.weights[0], 1)
        XCTAssertEqual(request.drawing.weights[1], 0.75, accuracy: 0.001)
    }

    func testTheRequestCarriesWhatIsOnScreen() {
        var key: ChartPlotKey?, input = Input()
        input.type = .stackedBars
        input.viewport = ChartPlotViewport(range: 0.25...0.75, left: 0...6, right: 1...2, leftTicks: [], rightTicks: [])
        input.motion = Self.motion([false, true])
        input.hovered = 2
        guard case let .series(request) = step(&key, input) else { return XCTFail("expected a plot") }
        XCTAssertEqual(request.rect, input.plotRect)
        XCTAssertEqual(request.viewport, input.viewport)
        XCTAssertEqual(request.drawing.data, input.data)
        XCTAssertEqual(request.drawing.type, .stackedBars)
        XCTAssertEqual(request.drawing.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(request.drawing.scale, 2)
        XCTAssertEqual(request.drawing.range, 0.25...0.75)
        XCTAssertEqual(request.drawing.left, 0...6)
        XCTAssertEqual(request.drawing.right, 1...2)
        XCTAssertEqual(request.drawing.weights, [0, 1])
        XCTAssertEqual(request.drawing.hoveredIndex, 2)
        XCTAssertEqual(key?.hoveredBarIndex, 2)
        XCTAssertEqual(key?.dataCount, 3)
        XCTAssertEqual(key?.seriesCount, 2)
    }
}
