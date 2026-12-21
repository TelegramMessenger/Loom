import LoomCoreAnimation
import QuartzCore
import XCTest
@testable import LoomUI

final class LayerAnimatorTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)

    @MainActor func testFramesDriveBoundTargetUntilReentrantAnimationFinishes() {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var time = 10.0
        var clockReads = 0
        let animator = LoomLayerAnimator(frames: frames, now: {
            clockReads += 1
            return time
        })
        let target = CALayer()
        target.position = CGPoint(x: 4, y: 7)
        target.opacity = 0.25
        let layer = animator.bind(target)
        XCTAssertEqual(layer.model, LoomLayerState(positionX: 4, positionY: 7, opacity: 0.25))
        XCTAssertFalse(animator.isRunning)

        let timing = linear
        var results: [Bool] = []
        animator.commit {
            $0.set(layer, .positionX, to: 12, timing: timing) { finished in
                results.append(finished)
                XCTAssertEqual(target.position.x, 12)
                XCTAssertFalse(animator.isRunning)
                animator.commit {
                    $0.set(layer, .opacity, to: 0.75, timing: timing) { results.append($0) }
                }
            }
        }
        XCTAssertTrue(animator.isRunning)
        XCTAssertEqual(target.position.x, 4)
        time = 10.5
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(target.position, CGPoint(x: 8, y: 7))
        XCTAssertTrue(results.isEmpty)
        time = 11
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(results, [true])
        XCTAssertTrue(animator.isRunning)
        time = 12
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(target.opacity, 0.75)
        XCTAssertEqual(results, [true, true])
        XCTAssertFalse(animator.isRunning)
        let idle = clockReads
        frames.deliver(now: 13, period: 1.0 / 60)
        XCTAssertEqual(clockReads, idle)
    }

    @MainActor func testRemovingLastLayerCancelsOnceAndStopsFrames() {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var time = 0.0
        var clockReads = 0
        let animator = LoomLayerAnimator(frames: frames, now: {
            clockReads += 1
            return time
        })
        let target = CALayer()
        let layer = animator.bind(target)
        var results: [Bool] = []
        animator.commit {
            $0.set(layer, .opacity, to: 0, timing: linear) { results.append($0) }
        }
        time = 0.5
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(target.opacity, 0.5)
        animator.remove(layer)
        XCTAssertFalse(layer.isAttached)
        XCTAssertFalse(animator.isRunning)
        XCTAssertEqual(results, [false])
        let idle = clockReads
        time = 2
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(clockReads, idle)
        XCTAssertEqual(target.opacity, 0.5)
        XCTAssertEqual(results, [false])
    }

    @MainActor func testRebindingTargetRetiresEarlierGeneration() {
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var time = 0.0
        let animator = LoomLayerAnimator(frames: frames, now: { time })
        let target = CALayer()
        let old = animator.bind(target)
        var results: [Bool] = []
        animator.commit {
            $0.set(old, .positionX, to: 60, timing: linear) { results.append($0) }
        }
        time = 0.5
        frames.deliver(now: time, period: 1.0 / 60)
        let current = animator.bind(target)
        XCTAssertEqual(current.model.positionX, 30)
        XCTAssertFalse(old.isAttached)
        XCTAssertFalse(animator.isRunning)
        XCTAssertEqual(results, [false])
        animator.commit {
            $0.set(old, .positionX, to: -10) { results.append($0) }
            $0.set(current, .positionY, to: 42)
        }
        XCTAssertEqual(results, [false, false])
        XCTAssertEqual(target.position, CGPoint(x: 30, y: 42))
    }

    @MainActor func testAnimationSubmittedWhileBindingStartsTheFrameLink() {
        final class ObservingLayer: CALayer {
            var moving: (() -> Void)?
            override var position: CGPoint {
                willSet {
                    let callback = moving
                    moving = nil
                    callback?()
                }
            }
        }
        let frames = LoomScreenFrames()
        frames.isForeground = false
        var time = 0.0
        let animator = LoomLayerAnimator(frames: frames, now: { time })
        let page = CALayer()
        let moving = animator.bind(page)
        let other = ObservingLayer()
        var finished: [Bool] = []
        let timing = linear
        other.moving = {
            animator.commit {
                $0.set(moving, .positionY, to: 40, timing: timing) { finished.append($0) }
            }
        }
        _ = animator.bind(other)
        XCTAssertTrue(animator.isRunning)
        time = 0.5
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(page.position.y, 20)
        time = 1
        frames.deliver(now: time, period: 1.0 / 60)
        XCTAssertEqual(page.position.y, 40)
        XCTAssertEqual(finished, [true])
        XCTAssertFalse(animator.isRunning)
    }
}
