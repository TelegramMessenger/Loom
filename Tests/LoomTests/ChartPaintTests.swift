import XCTest
import LoomCore

final class ChartPaintTests: XCTestCase {
    func testLinesAreRoundAndStepsAreMitered() {
        let line = ChartSeriesPaint(type: .line, weight: 1, highlighting: false)
        let step = ChartSeriesPaint(type: .step, weight: 1, highlighting: false)
        XCTAssertEqual(ChartSeriesPaint.lineWidth, 2)
        XCTAssertFalse(line.isMitered)
        XCTAssertTrue(step.isMitered)
    }

    func testPreviewThinsEveryLineExceptSteps() {
        XCTAssertEqual(ChartSeriesPaint.previewLineWidth(.line), 1)
        XCTAssertEqual(ChartSeriesPaint.previewLineWidth(.area), 1)
        XCTAssertEqual(ChartSeriesPaint.previewLineWidth(.step), 2)
    }

    func testLinesFadeWithTheirWeightAndFilledTypesStayOpaque() {
        for type in [ChartType.line, .area, .step] {
            XCTAssertEqual(ChartSeriesPaint(type: type, weight: 0.3, highlighting: false).opacity, 0.3, type.rawValue)
        }
        for type in [ChartType.bars, .stackedBars, .stackedArea, .percent] {
            XCTAssertEqual(ChartSeriesPaint(type: type, weight: 0.3, highlighting: false).opacity, 1, type.rawValue)
        }
    }

    func testHighlightingDimsTheOtherBars() {
        XCTAssertEqual(ChartSeriesPaint(type: .bars, weight: 1, highlighting: true).opacity, 0.5)
    }

    func testOnlyAreaChartsHaveAFillThatFadesWithTheSeries() {
        XCTAssertEqual(ChartSeriesPaint(type: .area, weight: 0.5, highlighting: false).fillOpacity, 0.5)
        XCTAssertNil(ChartSeriesPaint(type: .line, weight: 0.5, highlighting: false).fillOpacity)
        XCTAssertEqual(ChartSeriesPaint.fillAlpha, 0.28)
    }

    func testBarsUseTheStrongLineForGridAndBaseline() {
        let bars = ChartAxisPaint(type: .bars, dualAxis: false, seriesCount: 1)
        XCTAssertEqual([bars.grid, bars.baseline], [.barGrid, .barGrid])
        let line = ChartAxisPaint(type: .line, dualAxis: false, seriesCount: 1)
        XCTAssertEqual([line.grid, line.baseline], [.grid, .baseline])
        let dualStep = ChartAxisPaint(type: .step, dualAxis: true, seriesCount: 2)
        XCTAssertEqual([dualStep.grid, dualStep.baseline], [.grid, .baseline])
    }

    func testDualAxisLabelsTakeTheirSeriesColors() {
        let single = ChartAxisPaint(type: .line, dualAxis: false, seriesCount: 2)
        XCTAssertNil(single.leftSeries)
        XCTAssertNil(single.rightSeries)
        let dual = ChartAxisPaint(type: .line, dualAxis: true, seriesCount: 2)
        XCTAssertEqual(dual.leftSeries, 0)
        XCTAssertEqual(dual.rightSeries, 1)
        let lonely = ChartAxisPaint(type: .line, dualAxis: true, seriesCount: 1)
        XCTAssertEqual(lonely.leftSeries, 0)
        XCTAssertNil(lonely.rightSeries)
        XCTAssertNil(ChartAxisPaint(type: .line, dualAxis: true, seriesCount: 0).leftSeries)
    }

    func testLineRolesPickTheirColor() {
        let colors = ChartColors(dark: true)
        XCTAssertEqual(colors[.grid], colors.gridLine)
        XCTAssertEqual(colors[.barGrid], colors.barGridLine)
        XCTAssertEqual(colors[.baseline], colors.baseLine)
    }

    func testAxisLabelLeavesRoomAroundTextAndForTheIcon() {
        let plain = ChartAxisLabelLayout(textSize: CGSize(width: 20.2, height: 13.1), hasIcon: false)
        XCTAssertEqual(plain.size, CGSize(width: 23, height: 16))
        XCTAssertEqual(plain.textX, 0.5)
        let priced = ChartAxisLabelLayout(textSize: CGSize(width: 20.2, height: 13.1), hasIcon: true)
        XCTAssertEqual(priced.size, CGSize(width: 34, height: 16))
        XCTAssertEqual(priced.textX, 11.5)
        XCTAssertEqual(priced.iconOrigin, CGPoint(x: 0.5, y: 4))
    }

    func testTooltipInkBarTypeAndPlotXMinRules() {
        XCTAssertEqual(ChartType.allCases.filter(\.isBar), [.bars, .stackedBars])
        let data = ChartData(x: [10, 20], series: [ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2])])
        XCTAssertEqual([data.plotXMin(for: .line), data.plotXMin(for: .bars)], [10, 0])
        let input = ChartPlotInput(data: data, type: .bars, size: CGSize(width: 100, height: 50), scale: 1, range: 0...1, left: 0...2, right: nil, weights: [1])
        XCTAssertEqual(input.highlighting(1).hoveredIndex, 1)
        let resolved = [ChartTooltipDrawing.Ink.text, .softText, .secondary, .series(2)].map { $0.color(text: "t", secondary: "s", faded: { "\($0):\($1)" }, series: { "c\($0)" }) }
        XCTAssertEqual(resolved, ["t", "t:0.75", "s", "c2"])
    }
}
