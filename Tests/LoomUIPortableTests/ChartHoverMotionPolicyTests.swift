import LoomCore
@testable import LoomUI
import XCTest

final class ChartHoverMotionPolicyTests: XCTestCase {
    func testOffsetPieAndClear() {
        let rect = CGRect(x: 200, y: 120, width: 100, height: 60)
        let slices = [ChartPieSlice(seriesIndex: 2, sum: 1, fraction: 1, startAngle: 0, endAngle: 2 * .pi, percentText: "100%")]
        func change(_ x: CGFloat, from current: Int?) -> ChartMotion.PieHover? {
            ChartPieHoverPolicy.change(at: CGPoint(x: x, y: 150), plotRect: rect, slices: slices, current: current)
        }
        XCTAssertEqual(change(280, from: nil), .init(sliceCount: 1, slice: 0))
        XCTAssertNil(change(280, from: 0))
        XCTAssertEqual(change(281, from: 0), .init(sliceCount: 1, slice: nil))
        XCTAssertTrue(ChartPieHoverPolicy.shouldTick(animated: true, reduceMotion: false))
        XCTAssertFalse(ChartPieHoverPolicy.shouldTick(animated: true, reduceMotion: true))
        XCTAssertFalse(ChartPieHoverPolicy.shouldTick(animated: false, reduceMotion: false))
        XCTAssertEqual(ChartType.allCases.filter(ChartHoverClearPolicy.redrawPlot), [.bars, .stackedBars, .pie])
    }

    func testMotionDecisionsAndStep() {
        typealias Tick = ChartMotionTickPolicy
        XCTAssertEqual(Tick.sync(animate: false, hasRenderedOnce: true, isMoving: true), .settle)
        XCTAssertEqual(Tick.sync(animate: true, hasRenderedOnce: false, isMoving: true), .settle)
        XCTAssertEqual(Tick.sync(animate: true, hasRenderedOnce: true, isMoving: true), .startTicking)
        XCTAssertEqual(Tick.sync(animate: true, hasRenderedOnce: true, isMoving: false), .snap)
        var motion = ChartMotion()
        motion.snapPie(to: .init(sliceCount: 1, slice: nil))
        let pie = ChartMotion.PieHover(sliceCount: 1, slice: 0)
        XCTAssertFalse(Tick.step(&motion, elapsed: 0.02, toward: 0...1, pie: pie))
        XCTAssertGreaterThan(motion.piePop[0], 0)
        motion.settle(pie: pie)
        XCTAssertTrue(Tick.step(&motion, elapsed: 0.02, toward: 0...1, pie: pie))
    }
}
