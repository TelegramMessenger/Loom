import XCTest
@testable import LoomCore
@testable import LoomUI

final class ChartPortableTests: XCTestCase {
    private func sampleData(count: Int = 8) -> ChartData {
        let series = [
            ChartSeries(id: "y0", name: "Joined", color: nil, darkColor: nil, values: (0..<count).map { Double(10 + $0) }),
            ChartSeries(id: "y1", name: "Left", color: nil, darkColor: nil, values: (0..<count).map { Double(4 + $0) }),
            ChartSeries(id: "y2", name: "Muted", color: nil, darkColor: nil, values: (0..<count).map { Double(2 + $0 % 3) })
        ]
        return ChartData(x: (0..<count).map { Double($0 + 1) }, series: series)
    }

    func testPortablePlotGeometryBuildsAreaStepBarsAndPercent() throws {
        let data = sampleData()
        let layout = ChartPlotGeometry()
        let area = ChartPlotInput(data: data, type: .area, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...20, right: nil, weights: [1, 1, 1])
        let areaPaths = layout.makePaths(area)
        XCTAssertEqual(areaPaths.count, 3)
        XCTAssertNotNil(areaPaths.first?.underlay)
        let preview = layout.makePaths(ChartPlotInput(data: data, type: .area, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...20, right: nil, weights: [1, 1, 1], preview: true))
        XCTAssertTrue(preview.allSatisfy(\.stroke))
        XCTAssertNil(preview.first?.underlay)

        let step = try XCTUnwrap(layout.makePaths(ChartPlotInput(data: data, type: .step, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...20, right: nil, weights: [1, 0, 0], preview: true)).first)
        XCTAssertGreaterThan(step.path.points.count, 2)

        let bars = layout.makePaths(ChartPlotInput(data: data, type: .bars, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...20, right: nil, weights: [1, 0, 0.5], hoveredIndex: 2))
        XCTAssertEqual(bars.map(\.seriesIndex), [0, 2])
        XCTAssertNotNil(bars.first?.highlight)
        let cached = layout.makePaths(ChartPlotInput(data: data, type: .bars, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...20, right: nil, weights: [1, 0, 0.5]))
        XCTAssertEqual(cached.map(\.path), bars.map(\.path))
        XCTAssertNil(cached.first?.highlight)

        let percent = try XCTUnwrap(layout.makePaths(ChartPlotInput(data: data, type: .percent, size: CGSize(width: 80, height: 40), scale: 1, range: 0...1, left: 0...100, right: nil, weights: [1, 1, 1])).first)
        XCTAssertTrue(percent.path.closed)
        XCTAssertGreaterThanOrEqual(percent.path.points.count, 4)
    }

    func testLegendLayoutToggleSoloAndLastSeriesGuard() {
        let model = ChartLegendModel()
        model.boundsWidth = 320
        model.configure(
            seriesValue: .list([
                .record(["id": "y0", "name": "Joined", "values": .list([.double(1), .double(2)])]),
                .record(["id": "y1", "name": "Left", "values": .list([.double(1), .double(2)])]),
                .record(["id": "y2", "name": "Muted", "values": .list([.double(1), .double(2)])])
            ]),
            chartOptions: .null,
            chartVisible: .null
        )
        XCTAssertEqual(model.chipFrames.count, 3)
        XCTAssertEqual(model.hitChip(at: CGPoint(x: model.chipFrames[1].midX, y: model.chipFrames[1].midY)), 1)
        XCTAssertNil(model.hitChip(at: CGPoint(x: 0, y: 0)))
        XCTAssertEqual(model.toggle(index: 1), ["y0", "y2"])
        XCTAssertEqual(model.solo(index: 0), ["y0"])
        XCTAssertNil(model.toggle(index: 0))
        XCTAssertEqual(model.solo(index: 0), ["y0", "y1", "y2"])
        XCTAssertNil(model.toggle(index: 9))
        XCTAssertEqual(model.chipTitle(at: 0), "✓ Joined")
        model.configure(
            seriesValue: .list([
                .record(["id": "y0", "name": "Joined", "values": .list([.double(1)])]),
                .record(["id": "y1", "name": "Left", "values": .list([.double(1)])])
            ]),
            chartOptions: .null,
            chartVisible: .list([.string("y1")])
        )
        XCTAssertEqual(ChartVisibility.visibleIds(series: model.series, mask: model.visibleMask), ["y1"])
    }

    func testPreviewHandlePanNarrowRangeAndPagedSelection() throws {
        let preview = ChartPreviewModel()
        preview.bounds = CGSize(width: 320, height: 48)
        preview.configure(data: sampleData(), type: .line, options: ChartOptions(), range: .list([.double(0.2), .double(0.8)]), visible: .null)
        let width = preview.previewRect().width
        let rightEdge = 16 + 0.8 * width
        let grab = CGPoint(x: rightEdge + 10, y: 24)
        XCTAssertNil(preview.beginDrag(at: grab, clickCount: 1))
        XCTAssertNil(preview.continueDrag(to: grab))
        let moved = try XCTUnwrap(preview.continueDrag(to: CGPoint(x: grab.x - width * 0.1, y: 24)))
        XCTAssertEqual(moved.lowerBound, 0.2, accuracy: 1e-9)
        XCTAssertEqual(moved.upperBound, 0.7, accuracy: 1e-9)
        preview.endDrag()

        preview.configure(data: sampleData(), type: .line, options: ChartOptions(), range: .list([.double(0.4), .double(0.45)]), visible: .null)
        let middle = CGPoint(x: 16 + 0.425 * width, y: 24)
        XCTAssertNil(preview.beginDrag(at: middle, clickCount: 1))
        let panned = try XCTUnwrap(preview.continueDrag(to: CGPoint(x: middle.x + width * 0.2, y: 24)))
        XCTAssertEqual(panned.lowerBound, 0.6, accuracy: 1e-9)
        XCTAssertEqual(panned.upperBound, 0.65, accuracy: 1e-9)

        preview.configure(data: sampleData(), type: .line, options: ChartOptions(), range: .list([.double(0), .double(1)]), visible: .null)
        let reset = try XCTUnwrap(preview.beginDrag(at: CGPoint(x: 200, y: 24), clickCount: 2))
        XCTAssertEqual(reset, 0.0...1.0)
        XCTAssertEqual(preview.cursor(at: CGPoint(x: 160, y: 24)), .openHand)
        XCTAssertEqual(preview.cursor(at: CGPoint(x: 4, y: 24)), nil)

        var options = ChartOptions()
        options.paged = true
        preview.configure(data: sampleData(count: 7), type: .pie, options: options, range: .null, visible: .null)
        preview.beginPieZoom(data: sampleData(count: 7), range: ChartMath.pagedRange(index: 2, count: 7))
        XCTAssertTrue(preview.isPieZoomed)
        let next = try XCTUnwrap(preview.selectAdjacentPage(1))
        XCTAssertEqual(next, ChartMath.pagedRange(index: 3, count: 7))
        preview.endPieZoom()
        XCTAssertFalse(preview.isPieZoomed)
        let chrome = preview.chromeLayout()
        XCTAssertGreaterThan(chrome.frame.width, 0)
        XCTAssertEqual(chrome.preview.minX, 16)
    }

    func testTextCacheMeasureClearAndCurrencyGeometry() {
        ChartTextCache.clear()
        let first = ChartTextCache.measureWidth("Joined", size: 14, weight: .medium)
        let second = ChartTextCache.measureWidth("Joined", size: 14, weight: .medium)
        XCTAssertEqual(first, second)
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(ChartTextCache.weightCode(.regular), 0)
        XCTAssertEqual(ChartTextCache.weightCode(.bold), 3)
        let space = LoomColorSpace(name: LoomColorSpace.sRGB)!
        let label = ChartTextCache.label("Joined", size: 14, weight: .medium, color: loomChartRGB(0xFFFFFF), scale: 2, space: space)
        XCTAssertNotNil(label)
        XCTAssertEqual(ChartTextCache.currencyIconLead("TON"), 11)
        XCTAssertEqual(ChartTextCache.currencyIconLead(""), 0)
        XCTAssertEqual(ChartTextCache.currencyIconStrokes("TON").count, 2)
        XCTAssertEqual(ChartTextCache.currencyIconStrokes("XTR").first?.count, 11)
        ChartTextCache.clear()
        let again = ChartTextCache.label("Joined", size: 14, weight: .medium, color: loomChartRGB(0xFFFFFF), scale: 2, space: space)
        XCTAssertEqual(again?.size, label?.size)
        let palette = ChartPalette.light
        XCTAssertFalse(palette.isDark)
        XCTAssertEqual(palette.seriesColor(sampleData().series[0], index: 0, resolvedDark: nil, resolvedLight: nil), loomChartRGB(0x3497ED))
        XCTAssertTrue(ChartPalette.dark.isDark)
    }

    func testRangeSelectionRestoresOverviewAfterZoom() {
        var selection = ChartRangeSelection()
        selection.configure(0.2...1, zoomed: false, changedData: true)
        selection.select(0.4...0.8)
        selection.configure(0...1, zoomed: true, changedData: true)
        XCTAssertEqual(selection.range, 0...1)
        selection.select(0.3...0.8)
        selection.configure(0.2...1, zoomed: false, changedData: true)
        XCTAssertEqual(selection.range, 0.4...0.8)
        selection.configure(0.1...0.9, zoomed: false, changedData: false)
        XCTAssertEqual(selection.range, 0.1...0.9)
    }

    func testChartStateHoverScalesAnimationAndTooltip() throws {
        let chart = ChartLayerModel()
        chart.bounds = CGSize(width: 440, height: 250)
        chart.reduceMotion = true
        var options = ChartOptions()
        options.animated = false
        options.header = true
        options.zoomable = true
        let data = sampleData(count: 30)
        _ = chart.configure(data: data, type: .line, options: options, range: .list([.double(0), .double(1)]), visible: .null, palette: .light)
        chart.markRendered()
        XCTAssertEqual(chart.presentation, .chart)
        XCTAssertEqual(chart.effectiveType, .line)
        let plot = chart.plotRect()
        XCTAssertEqual(plot.minX, 16)
        XCTAssertEqual(plot.minY, 40)
        let hover = chart.hover(at: CGPoint(x: plot.midX, y: plot.midY))
        XCTAssertTrue(hover.changed)
        XCTAssertNotNil(chart.hoveredIndex)
        XCTAssertEqual(chart.click(at: CGPoint(x: plot.midX, y: plot.midY), tooltipFrame: nil, tooltipHidden: true), .zoom(x: data.x[chart.hoveredIndex!], index: chart.hoveredIndex!))
        XCTAssertFalse(chart.leftTicks.isEmpty)
        XCTAssertGreaterThan(chart.leftScale.range.upperBound, chart.leftScale.range.lowerBound)
        let input = try XCTUnwrap(chart.plotInput(scale: 1))
        XCTAssertEqual(input.type, .line)
        let layout = chart.axisLayout(scale: 1, leftTickSizes: chart.leftTicks.map { _ in CGSize(width: 24, height: 12) }, rightTickSizes: [], xTickSizes: [:])
        XCTAssertFalse(layout.gridFrames.isEmpty)
        XCTAssertEqual(layout.baseline.width, plot.width)
        let tip = try XCTUnwrap(chart.tooltipContent(index: chart.hoveredIndex ?? 0))
        XCTAssertEqual(tip.rows.count, 3)
        XCTAssertGreaterThan(chart.tooltipSize(tip).width, 60)
        XCTAssertNotNil(chart.hoverLineX(index: chart.hoveredIndex ?? 0))
        XCTAssertEqual(chart.headerTitle().isEmpty, false)

        chart.applyInteractiveVisible(["y0"])
        XCTAssertEqual(chart.visibleMask, [true, false, false])
        _ = chart.applyInteractiveRange(0.2...0.6)
        XCTAssertEqual(chart.effectiveRange, 0.2...0.6)

        options.zoomToPie = true
        _ = chart.configure(data: data, type: .percent, options: options, range: .list([.double(0.2), .double(0.9)]), visible: .null, palette: .dark)
        chart.markRendered()
        _ = chart.hover(at: CGPoint(x: plot.midX, y: plot.midY))
        XCTAssertEqual(chart.click(at: CGPoint(x: plot.midX, y: plot.midY), tooltipFrame: nil, tooltipHidden: true), .internalHandled)
        XCTAssertEqual(chart.effectiveType, .pie)
        XCTAssertTrue(chart.isEffectivelyZoomed)
        chart.zoomOutButtonFrame = CGRect(x: 12, y: 7, width: 80, height: 26)
        XCTAssertEqual(chart.click(at: CGPoint(x: 20, y: 16), tooltipFrame: nil, tooltipHidden: true), .internalHandled)
        XCTAssertEqual(chart.effectiveType, .percent)

        options.loading = true
        _ = chart.configure(data: data, type: .line, options: options, range: .null, visible: .null, palette: .light)
        XCTAssertEqual(chart.presentation, .loading)
        options.loading = false
        options.error = "Unavailable"
        _ = chart.configure(data: data, type: .line, options: options, range: .null, visible: .null, palette: .light)
        XCTAssertEqual(chart.presentation, .error)

        options.error = ""
        options.animated = true
        chart.reduceMotion = false
        _ = chart.configure(data: data, type: .line, options: options, range: .list([.double(0), .double(1)]), visible: .list([.bool(true), .bool(true), .bool(true)]), palette: .light)
        chart.markRendered()
        chart.applyInteractiveVisible(["y0", "y1", "y2"])
        var settle = 0.0
        chart.markFrameTime(settle)
        for _ in 0..<40 {
            settle += 0.03
            chart.stepAnimation(now: settle)
        }
        XCTAssertEqual(chart.currentWeights, [1, 1, 1])
        chart.markFrameTime(settle)
        chart.applyInteractiveVisible(["y0"])
        XCTAssertEqual(chart.visibleMask, [true, false, false])
        XCTAssertEqual(chart.targetWeights, [1, 0, 0])
        XCTAssertEqual(chart.currentWeights, [1, 1, 1])
        XCTAssertTrue(chart.needsAnimation())
        var now = 0.0
        for _ in 0..<40 {
            now += 0.03
            chart.stepAnimation(now: now)
        }
        XCTAssertFalse(chart.needsAnimation())
        chart.reset()
        XCTAssertTrue(chart.data.isEmpty)
    }

    func testLegendMeasureUsesPortableTextWidth() {
        let titles = ["Alpha", "Beta"]
        let layout = ChartLegendLayout.frames(width: 320, titles: titles) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }
        XCTAssertEqual(layout.frames.count, 2)
        XCTAssertGreaterThan(layout.height, 0)
        let skeleton = ChartLegendLayout.skeletonHeight(width: 320, seriesCount: 3) { title in
            ChartTextCache.measureWidth(title, size: 14, weight: .medium)
        }
        XCTAssertGreaterThan(skeleton, ChartLegendLayout.baseCardContentHeight)
    }
}
