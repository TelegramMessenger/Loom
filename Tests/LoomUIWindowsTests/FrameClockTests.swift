import Dispatch
import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class FrameClockTests: XCTestCase {
    private final class Log: LoomAnimationDelegate {
        var started: Double?
        var stopped: Double?
        var finished: Bool?

        func animationDidStart(_ anim: LoomAnimation) {
            started = LoomCACurrentMediaTime()
        }

        func animationDidStop(_ anim: LoomAnimation, finished flag: Bool) {
            stopped = LoomCACurrentMediaTime()
            finished = flag
        }
    }

    private static let thread = try! LoomCompositionThread()

    private func scene() -> (LoomVisualHost, LoomCoreLayer, LoomCoreLayer) {
        let root = LoomCoreLayer()
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let parent = LoomCoreLayer()
        parent.frame = root.bounds
        let square = LoomCoreLayer()
        square.frame = CGRect(x: 90, y: 90, width: 20, height: 20)
        parent.addSublayer(square)
        root.addSublayer(parent)
        let host = LoomVisualHost(root: root, thread: Self.thread)
        LoomTransaction.flush()
        return (host, parent, square)
    }

    private func fade(_ duration: Double, _ log: Log) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: "opacity")
        animation.fromValue = NSNumber(value: 1.0)
        animation.toValue = NSNumber(value: 0.0)
        animation.duration = duration
        animation.delegate = log
        return animation
    }

    private func commit(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    func testAnAnimationEndsAndTellsItsDelegateOnTimeWithoutTickingEachFrame() throws {
        let (host, _, square) = scene()
        let log = Log()
        let ticks = Self.thread.frames.ticks
        commit { square.add(fade(0.2, log), forKey: "fade") }
        let end = try XCTUnwrap(square.animation(forKey: "fade")).beginTime + 0.2
        try LoomCompositionThread.run(milliseconds: 400)
        XCTAssertNotNil(log.started)
        XCTAssertEqual(log.finished, true)
        XCTAssertNil(square.animationKeys())
        let stopped = try XCTUnwrap(log.stopped)
        XCTAssertLessThan(abs(stopped - end), 0.02)
        XCTAssertLessThanOrEqual(Self.thread.frames.ticks - ticks, 4)
        withExtendedLifetime(host) {}
    }

    func testAPausedAnimationWaitsWithoutTickingAndEndsWhenResumed() throws {
        let (host, parent, square) = scene()
        let log = Log()
        commit {
            parent.speed = 0
            parent.timeOffset = 50
        }
        commit { square.add(fade(0.1, log), forKey: "fade") }
        try LoomCompositionThread.run(milliseconds: 100)
        let ticks = Self.thread.frames.ticks
        try LoomCompositionThread.run(milliseconds: 300)
        XCTAssertEqual(Self.thread.frames.ticks, ticks)
        XCTAssertNil(log.stopped)
        commit {
            parent.speed = 1
            parent.timeOffset = 50 - LoomCACurrentMediaTime()
        }
        try LoomCompositionThread.run(milliseconds: 300)
        XCTAssertEqual(log.finished, true)
        XCTAssertNil(square.animationKeys())
        withExtendedLifetime(host) {}
    }

    func testTheLoopRunsTheMainQueue() throws {
        _ = Self.thread
        var ran = false
        DispatchQueue.main.async { ran = true }
        try LoomCompositionThread.run(milliseconds: 50)
        XCTAssertTrue(ran)
    }
}
