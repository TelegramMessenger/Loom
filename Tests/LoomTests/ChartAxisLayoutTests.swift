import Foundation
@testable import LoomCore
import LoomGeometry
import XCTest

final class ChartAxisLayoutTests: XCTestCase {
    func testUsesBarGridMatchesChartTypesAndDualAxisStep() {
        XCTAssertTrue(ChartAxisLayout.usesBarGrid(type: .bars, dualAxis: false))
        XCTAssertTrue(ChartAxisLayout.usesBarGrid(type: .stackedBars, dualAxis: false))
        XCTAssertTrue(ChartAxisLayout.usesBarGrid(type: .percent, dualAxis: false))
        XCTAssertTrue(ChartAxisLayout.usesBarGrid(type: .step, dualAxis: false))
        XCTAssertFalse(ChartAxisLayout.usesBarGrid(type: .step, dualAxis: true))
        XCTAssertFalse(ChartAxisLayout.usesBarGrid(type: .line, dualAxis: false))
    }

    func testActiveGridTicksSelectsRightAxisWhenDualAndLeftHidden() {
        let leftTicks = [ChartYTick(value: 0, normalizedY: 0, label: "0"), ChartYTick(value: 100, normalizedY: 1, label: "100")]
        let rightTicks = [ChartYTick(value: 0, normalizedY: 0, label: "0%"), ChartYTick(value: 50, normalizedY: 1, label: "50%")]

        let normal = ChartAxisLayout.activeGridTicks(
            leftTicks: leftTicks,
            leftRange: 0...100,
            rightTicks: rightTicks,
            rightRange: 0...50,
            dualAxis: true,
            leftVisible: true
        )
        XCTAssertEqual(normal.ticks, leftTicks)
        XCTAssertEqual(normal.range, 0...100)

        let rightActive = ChartAxisLayout.activeGridTicks(
            leftTicks: leftTicks,
            leftRange: 0...100,
            rightTicks: rightTicks,
            rightRange: 0...50,
            dualAxis: true,
            leftVisible: false
        )
        XCTAssertEqual(rightActive.ticks, rightTicks)
        XCTAssertEqual(rightActive.range, 0...50)

        let fallbackRange = ChartAxisLayout.activeGridTicks(
            leftTicks: leftTicks,
            leftRange: 0...100,
            rightTicks: rightTicks,
            rightRange: nil,
            dualAxis: true,
            leftVisible: false
        )
        XCTAssertEqual(fallbackRange.ticks, rightTicks)
        XCTAssertEqual(fallbackRange.range, 0...100)
    }

    func testGridFramesSnapToPixelsAndFilterNearBaselineOrOutOfBounds() {
        let plot = CGRect(x: 16, y: 20, width: 300, height: 200)
        let ticks = [
            ChartYTick(value: 0, normalizedY: 0, label: "0"),
            ChartYTick(value: 50, normalizedY: 0.5, label: "50"),
            ChartYTick(value: 100, normalizedY: 1, label: "100"),
            ChartYTick(value: 120, normalizedY: 1.2, label: "120")
        ]
        let result = ChartAxisLayout.gridFrames(ticks: ticks, range: 0...100, plotRect: plot, scale: 2)
        XCTAssertEqual(result.baseline, CGRect(x: 16, y: 219.75, width: 300, height: 0.5))
        XCTAssertEqual(result.lines.count, 2)
        XCTAssertEqual(result.lines[0], CGRect(x: 16, y: 119.75, width: 300, height: 0.5))
        XCTAssertEqual(result.lines[1], CGRect(x: 16, y: 19.75, width: 300, height: 0.5))
    }

    func testYTickLabelFrameAlignsLeftRightAndClipsOutsidePlot() {
        let plot = CGRect(x: 16, y: 20, width: 300, height: 200)
        let label = CGSize(width: 28, height: 14)

        let left = ChartAxisLayout.yTickLabelFrame(value: 50, range: 0...100, plotRect: plot, labelSize: label, rightAligned: false)
        XCTAssertEqual(left, CGRect(x: 16, y: 101, width: 28, height: 14))

        let right = ChartAxisLayout.yTickLabelFrame(value: 50, range: 0...100, plotRect: plot, labelSize: label, rightAligned: true)
        XCTAssertEqual(right, CGRect(x: 288, y: 101, width: 28, height: 14))

        XCTAssertNil(ChartAxisLayout.yTickLabelFrame(value: -10, range: 0...100, plotRect: plot, labelSize: label, rightAligned: false))
        XCTAssertNil(ChartAxisLayout.yTickLabelFrame(value: 110, range: 0...100, plotRect: plot, labelSize: label, rightAligned: true))
    }

    func testXTickLabelFrameMapsVisibleSubrange() {
        let plot = CGRect(x: 16, y: 20, width: 300, height: 200)
        let label = CGSize(width: 40, height: 14)
        let frame = ChartAxisLayout.xTickLabelFrame(
            value: 75,
            plotXMin: 0,
            xMax: 100,
            visibleRange: 0.5...1.0,
            plotRect: plot,
            labelSize: label
        )
        XCTAssertEqual(frame, CGRect(x: 127, y: 226, width: 40, height: 14))
    }
}
