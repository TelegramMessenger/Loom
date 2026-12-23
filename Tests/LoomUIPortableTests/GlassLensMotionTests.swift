import LoomCore
@testable import LoomUI
import XCTest

final class GlassLensMotionTests: XCTestCase {
    func testLiveMotionWaitsForItsFrameEvenWithATimerTick() {
        var grid = MetalGlassSegmentedLens.FrameGrid(origin: 0, period: 0.01)
        grid.noteFrame(target: 0.01, timestamp: 0)
        let receipt = 0.012
        let target = grid.target(after: receipt, frames: 0)
        XCTAssertNil(GlassLensMotion.startTime(receipt: receipt, replaying: false, grid: grid, timerTime: 9))
        grid.noteFrame(target: target, timestamp: target - grid.period)
        XCTAssertEqual(GlassLensMotion.startTime(receipt: receipt, replaying: false, grid: grid, timerTime: 9), target)
    }

    func testReplayUsesTheReceiptAndTimerWaitsForItsFirstTick() {
        let grid = MetalGlassSegmentedLens.FrameGrid(origin: 0, period: 0.01)
        XCTAssertEqual(GlassLensMotion.startTime(receipt: 1, replaying: true, grid: grid, timerTime: 3), 1)
        XCTAssertNil(GlassLensMotion.startTime(receipt: 1, replaying: false, grid: nil, timerTime: nil))
        XCTAssertEqual(GlassLensMotion.startTime(receipt: 1, replaying: false, grid: nil, timerTime: 3), 3)
    }

    func testMovingByMoreThanAPointOverridesLiftAndDrop() {
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 1, from: 0, to: 1), .lift)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: -1, from: 1, to: 0), .drop)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 1.01, from: 0, to: 1), .move)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: -1.01, from: 1, to: 0), .move)
        XCTAssertEqual(GlassLensMotion.spring(centerDelta: 0, from: 0.5, to: 0.5), .move)
    }
}
