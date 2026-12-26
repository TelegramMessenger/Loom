import Foundation
@testable import LoomCore
@testable import LoomUI
import XCTest

final class ChartPlotStateTests: XCTestCase {
    private let data = ChartData(x: [0, 10, 20, 30, 40], series: [
        ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [0, 25, 50, 75, 100]),
        ChartSeries(id: "b", name: "B", color: nil, darkColor: nil, values: [10, 20, 30, 40, 50]),
        ChartSeries(id: "c", name: "C", color: nil, darkColor: nil, values: [100, 75, 50, 25, 0]),
    ])

    private func makeViewport(
        range: ClosedRange<Double> = 0...1,
        left: ClosedRange<Double> = 0...100,
        right: ClosedRange<Double>? = nil
    ) -> ChartPlotViewport {
        ChartPlotViewport(
            range: range,
            left: left,
            right: right,
            leftTicks: [ChartYTick(value: left.lowerBound, normalizedY: 0, label: "0")],
            rightTicks: right.map { [ChartYTick(value: $0.upperBound, normalizedY: 1, label: "max")] } ?? []
        )
    }

    func testViewportSnapshotAndDualAxisRangeSelection() {
        let dual = makeViewport(range: 0.2...0.8, left: 0...100, right: 10...60)
        XCTAssertEqual(dual, makeViewport(range: 0.2...0.8, left: 0...100, right: 10...60))
        XCTAssertNotEqual(dual, makeViewport(range: 0.2...0.9, left: 0...100, right: 10...60))
        XCTAssertEqual(dual.yRange(forSeries: 0, dualAxis: false), 0...100)
        XCTAssertEqual(dual.yRange(forSeries: 1, dualAxis: false), 0...100)
        XCTAssertEqual(dual.yRange(forSeries: 0, dualAxis: true), 0...100)
        XCTAssertEqual(dual.yRange(forSeries: 1, dualAxis: true), 10...60)
        XCTAssertEqual(dual.yRange(forSeries: 2, dualAxis: true), 0...100)

        let single = makeViewport(left: 5...50, right: nil)
        XCTAssertEqual(single.yRange(forSeries: 1, dualAxis: true), 5...50)
    }

    func testPlotKeyQuantizationDeterminismAndBarHoverGate() {
        let baseStamp = ChartPlotKey.quantizedStamp([1.0, 0.5004, 0.0])
        XCTAssertEqual(baseStamp, ChartPlotKey.quantizedStamp([1.0, 0.5001, 0.0]))
        XCTAssertNotEqual(baseStamp, ChartPlotKey.quantizedStamp([1.0, 0.5006, 0.0]))
        XCTAssertNotEqual(ChartPlotKey.quantizedStamp([1.0, 0.0]), ChartPlotKey.quantizedStamp([0.0, 1.0]))
        XCTAssertNotEqual(ChartPlotKey.quantizedStamp([]), ChartPlotKey.quantizedStamp([0.0]))

        func key(
            type: ChartType = .line,
            left: ClosedRange<Double> = 0...100.0004,
            right: ClosedRange<Double>? = nil,
            weights: [Double] = [1.0, 0.5004, 0.0],
            piePopStamp: UInt64 = 0,
            hoveredIndex: Int? = nil
        ) -> ChartPlotKey {
            ChartPlotKey(
                size: CGSize(width: 300, height: 150),
                scale: 2,
                type: type,
                dualAxis: right != nil,
                style: .glass,
                range: 0...1,
                left: left,
                right: right,
                weights: weights,
                piePopStamp: piePopStamp,
                hoveredIndex: hoveredIndex,
                themeIdentity: 7,
                dataCount: data.count,
                seriesCount: data.series.count
            )
        }

        XCTAssertEqual(key(), key(left: 0...100.0001, weights: [1.0, 0.5001, 0.0]))
        XCTAssertNotEqual(key(), key(left: 0...100.0006))
        XCTAssertNotEqual(key(right: 0...50.0004), key(right: 0...50.0006))
        XCTAssertEqual(key(right: 0...50.0004), key(right: 0...50.0001))
        XCTAssertNotEqual(key(), key(weights: [1.0, 0.5006, 0.0]))
        XCTAssertNotEqual(key(piePopStamp: ChartPlotKey.quantizedStamp([0.0])), key(piePopStamp: ChartPlotKey.quantizedStamp([0.25])))

        for barType in [ChartType.bars, .stackedBars] {
            let unhovered = key(type: barType, hoveredIndex: nil)
            let hovered = key(type: barType, hoveredIndex: 2)
            XCTAssertEqual(unhovered.hoveredBarIndex, -1)
            XCTAssertEqual(hovered.hoveredBarIndex, 2)
            XCTAssertNotEqual(unhovered, hovered)
        }

        for nonBarType in [ChartType.line, .area, .stackedArea, .percent, .step, .pie] {
            let unhovered = key(type: nonBarType, hoveredIndex: nil)
            let hovered = key(type: nonBarType, hoveredIndex: 2)
            XCTAssertEqual(unhovered.hoveredBarIndex, -1)
            XCTAssertEqual(hovered.hoveredBarIndex, -1)
            XCTAssertEqual(unhovered, hovered)
        }
    }

    func testPlotStateEpochCoalescingAndStaleInvalidation() throws {
        var state = ChartPlotState()
        let rect = CGRect(x: 16, y: 40, width: 200, height: 100)

        func makeRequest(_ range: ClosedRange<Double>) -> ChartPlotRequest {
            let viewport = makeViewport(range: range)
            let plan = ChartPlotPresentationPlan(
                data: data,
                type: .line,
                size: rect.size,
                scale: 2,
                viewport: viewport,
                weights: [1, 1, 1],
                hoveredIndex: nil
            )
            return ChartPlotRequest(plan: plan, rect: rect, viewport: viewport)
        }

        XCTAssertEqual(state.plotEpoch, 0)
        XCTAssertNil(state.renderingPlotEpoch)
        XCTAssertNil(state.pendingPlot)
        XCTAssertNil(state.presentedViewport)
        XCTAssertFalse(state.isRendering)
        XCTAssertFalse(state.isRenderingCurrentEpoch)
        XCTAssertNil(state.beginRender())

        let first = makeRequest(0...0.9)
        state.queue(first)
        XCTAssertEqual(state.pendingPlot?.viewport, first.viewport)

        let firstJob = try XCTUnwrap(state.beginRender())
        XCTAssertEqual(firstJob.epoch, 0)
        XCTAssertEqual(firstJob.request.viewport, first.viewport)
        XCTAssertNil(state.pendingPlot)
        XCTAssertTrue(state.isRendering)
        XCTAssertTrue(state.isRenderingCurrentEpoch)

        let dropped = makeRequest(0...0.8)
        let coalesced = makeRequest(0...0.6)
        state.queue(dropped)
        state.queue(coalesced)
        XCTAssertEqual(state.pendingPlot?.viewport, coalesced.viewport)
        XCTAssertNil(state.beginRender())
        XCTAssertFalse(state.finishRender(epoch: 99))
        XCTAssertTrue(state.isRendering)

        XCTAssertTrue(state.finishRender(epoch: firstJob.epoch))
        XCTAssertFalse(state.isRendering)
        XCTAssertFalse(state.isRenderingCurrentEpoch)
        state.markPresented(firstJob.request.viewport)
        XCTAssertEqual(state.presentedViewport, first.viewport)

        let secondJob = try XCTUnwrap(state.beginRender())
        XCTAssertEqual(secondJob.epoch, 0)
        XCTAssertEqual(secondJob.request.viewport, coalesced.viewport)

        state.queue(makeRequest(0...0.5))
        state.invalidatePlot()
        XCTAssertEqual(state.plotEpoch, 1)
        XCTAssertNil(state.pendingPlot)
        XCTAssertNil(state.presentedViewport)
        XCTAssertTrue(state.isRendering)
        XCTAssertFalse(state.isRenderingCurrentEpoch)

        XCTAssertFalse(state.finishRender(epoch: secondJob.epoch))
        XCTAssertFalse(state.isRendering)

        let third = makeRequest(0.2...0.7)
        state.queue(third)
        let thirdJob = try XCTUnwrap(state.beginRender())
        XCTAssertEqual(thirdJob.epoch, 1)
        XCTAssertTrue(state.finishRender(epoch: thirdJob.epoch))
        state.markPresented(thirdJob.request.viewport)
        XCTAssertEqual(state.presentedViewport, third.viewport)
    }

    func testPresentationPlanParametersAndOpacityRules() {
        let viewport = makeViewport(range: 0.1...0.9, left: 0...100, right: 0...50)
        let size = CGSize(width: 240, height: 120)
        let weights = [1.0, 0.4, 0.0]

        let area = ChartPlotPresentationPlan(
            data: data, type: .area, size: size, scale: 2, viewport: viewport, weights: weights, hoveredIndex: 2
        )
        XCTAssertEqual(area.frame, CGRect(origin: .zero, size: size))
        XCTAssertTrue(area.hasArea)
        XCTAssertFalse(area.hasHighlight)
        XCTAssertEqual(area.strokeStyle, .rounded)
        XCTAssertNil(area.drawing.hoveredIndex)
        XCTAssertEqual(area.drawing.range, 0.1...0.9)
        XCTAssertEqual(area.drawing.left, 0...100)
        XCTAssertEqual(area.drawing.right, 0...50)
        XCTAssertEqual(area.seriesOpacity(forSeries: 1), 0.4, accuracy: 1e-6)
        XCTAssertEqual(area.areaOpacity(forSeries: 1), 0.4, accuracy: 1e-6)
        XCTAssertEqual(area.visibleAreaCount(pathCount: 3), 3)
        XCTAssertEqual(area.visibleHighlightCount(pathCount: 3), 0)

        let step = ChartPlotPresentationPlan(
            data: data, type: .step, size: size, scale: 1, viewport: viewport, weights: weights, hoveredIndex: 1
        )
        XCTAssertFalse(step.hasArea)
        XCTAssertFalse(step.hasHighlight)
        XCTAssertEqual(step.strokeStyle, .step)
        XCTAssertNil(step.drawing.hoveredIndex)
        XCTAssertEqual(step.seriesOpacity(forSeries: 1), 0.4, accuracy: 1e-6)

        let barsHovered = ChartPlotPresentationPlan(
            data: data, type: .bars, size: size, scale: 1, viewport: viewport, weights: weights, hoveredIndex: 3
        )
        XCTAssertTrue(barsHovered.hasHighlight)
        XCTAssertEqual(barsHovered.drawing.hoveredIndex, 3)
        XCTAssertEqual(barsHovered.seriesOpacity(forSeries: 0), 0.5, accuracy: 1e-6)
        XCTAssertEqual(barsHovered.visibleHighlightCount(pathCount: 2), 2)

        let barsPlain = ChartPlotPresentationPlan(
            data: data, type: .stackedBars, size: size, scale: 1, viewport: viewport, weights: weights, hoveredIndex: nil
        )
        XCTAssertFalse(barsPlain.hasHighlight)
        XCTAssertEqual(barsPlain.seriesOpacity(forSeries: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(barsPlain.visibleHighlightCount(pathCount: 2), 0)

        let stackedArea = ChartPlotPresentationPlan(
            data: data, type: .stackedArea, size: size, scale: 1, viewport: viewport, weights: weights, hoveredIndex: 2
        )
        XCTAssertFalse(stackedArea.hasHighlight)
        XCTAssertNil(stackedArea.drawing.hoveredIndex)
        XCTAssertEqual(stackedArea.seriesOpacity(forSeries: 1), 1, accuracy: 1e-6)
    }

    func testOverlayCrosshairAndBulletGeometryAndVisibility() throws {
        let plotRect = CGRect(x: 16, y: 40, width: 200, height: 100)
        let viewport = makeViewport(range: 0.25...0.75, left: 0...100, right: 0...50)

        XCTAssertNil(ChartPlotOverlay(data: data, type: .line, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: nil, plotRect: plotRect, viewport: viewport))
        XCTAssertNil(ChartPlotOverlay(data: data, type: .line, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: -1, plotRect: plotRect, viewport: viewport))
        XCTAssertNil(ChartPlotOverlay(data: data, type: .line, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: data.count, plotRect: plotRect, viewport: viewport))
        XCTAssertNil(ChartPlotOverlay(data: data, type: .pie, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: 2, plotRect: plotRect, viewport: viewport))

        let line = try XCTUnwrap(ChartPlotOverlay(
            data: data, type: .line, dualAxis: false, visibleMask: [true, false], hoveredIndex: 2, plotRect: plotRect, viewport: viewport
        ))
        XCTAssertEqual(line.hoveredIndex, 2)
        XCTAssertEqual(line.x, 100, accuracy: 1e-6)
        XCTAssertEqual(line.crosshairFrame, CGRect(x: 100, y: 0, width: 1, height: 100))
        XCTAssertEqual(line.bullets.map(\.seriesIndex), [0, 2])
        XCTAssertEqual(line.bullets[0].frame, CGRect(x: 96, y: 46, width: 8, height: 8))
        XCTAssertEqual(line.bullets[1].frame, CGRect(x: 96, y: 46, width: 8, height: 8))

        let fullViewport = makeViewport(range: 0...1, left: 0...100, right: 0...50)
        let dualStep = try XCTUnwrap(ChartPlotOverlay(
            data: data, type: .step, dualAxis: true, visibleMask: [true, true, false], hoveredIndex: 1, plotRect: plotRect, viewport: fullViewport
        ))
        XCTAssertEqual(dualStep.x, 60, accuracy: 1e-6)
        XCTAssertEqual(dualStep.crosshairFrame, CGRect(x: 60, y: 0, width: 1, height: 100))
        XCTAssertEqual(dualStep.bullets.map(\.seriesIndex), [0, 1])
        XCTAssertEqual(dualStep.bullets[0].frame, CGRect(x: 56, y: 71, width: 8, height: 8))
        XCTAssertEqual(dualStep.bullets[1].frame, CGRect(x: 56, y: 56, width: 8, height: 8))

        let stacked = try XCTUnwrap(ChartPlotOverlay(
            data: data, type: .stackedArea, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: 2, plotRect: plotRect, viewport: fullViewport
        ))
        XCTAssertEqual(stacked.crosshairFrame, CGRect(x: 100, y: 0, width: 1, height: 100))
        XCTAssertTrue(stacked.bullets.isEmpty)

        let bars = try XCTUnwrap(ChartPlotOverlay(
            data: data, type: .bars, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: 1, plotRect: plotRect, viewport: fullViewport
        ))
        XCTAssertNil(bars.crosshairFrame)
        XCTAssertTrue(bars.bullets.isEmpty)
        XCTAssertEqual(bars.x, 80, accuracy: 1e-6)

        let stackedBars = try XCTUnwrap(ChartPlotOverlay(
            data: data, type: .stackedBars, dualAxis: false, visibleMask: [true, true, true], hoveredIndex: 1, plotRect: plotRect, viewport: fullViewport
        ))
        XCTAssertNil(stackedBars.crosshairFrame)
        XCTAssertTrue(stackedBars.bullets.isEmpty)
        XCTAssertEqual(stackedBars.x, 80, accuracy: 1e-6)
    }
}
