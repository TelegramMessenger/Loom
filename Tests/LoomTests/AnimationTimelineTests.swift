import XCTest
import LoomCoreAnimation

final class AnimationTimelineTests: XCTestCase {
    private func linear(_ duration: Double, delay: Double = 0) -> LoomAnimationTiming {
        LoomAnimationTiming(kind: .timing("linear"), duration: duration, delay: delay)
    }

    private func slideAndFade(on timeline: LoomAnimationTimeline) -> LoomAnimationLayer {
        let layer = timeline.makeLayer(.init(opacity: 0))
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 120, timing: linear(0.3))
            $0.set(layer, .opacity, to: 1, timing: linear(0.3))
        }
        return layer
    }

    func testRetargetPreservesVisiblePositionAndOriginalFade() {
        var frames = [[LoomAnimationUpdate]]()
        let timeline = LoomAnimationTimeline { updates in
            for update in updates {
                XCTAssertEqual(update.layer.presentation[update.property], update.value)
            }
            frames.append(updates)
        }
        let layer = slideAndFade(on: timeline)
        XCTAssertEqual(layer.model, LoomLayerState(positionX: 120))
        XCTAssertEqual(layer.presentation, LoomLayerState(opacity: 0))
        XCTAssertTrue(frames.isEmpty)

        timeline.advance(to: 0.15)
        let midpoint = LoomLayerState(positionX: 60, opacity: 0.5)
        XCTAssertEqual(layer.presentation, midpoint)
        XCTAssertEqual(frames.first?.count, 2)
        XCTAssertEqual(Set(frames.first?.map(\.property) ?? []), [.positionX, .opacity])
        timeline.commit(at: 0.15) {
            $0.set(layer, .positionX, to: 20, timing: linear(0.2))
        }
        XCTAssertEqual(layer.model, LoomLayerState(positionX: 20))
        XCTAssertEqual(layer.presentation, midpoint)
        XCTAssertEqual(frames.count, 1)

        timeline.advance(to: 0.25)
        XCTAssertEqual(layer.presentation.positionX, 40, accuracy: 1e-9)
        XCTAssertEqual(layer.presentation.opacity, 5.0 / 6, accuracy: 1e-9)
        timeline.advance(to: 0.3)
        XCTAssertEqual(layer.presentation.opacity, 1)
        XCTAssertEqual(layer.presentation.positionX, 30, accuracy: 1e-9)
        XCTAssertTrue(timeline.hasAnimations)
        timeline.advance(to: 0.35)
        XCTAssertEqual(layer.presentation, layer.model)
        XCTAssertFalse(timeline.hasAnimations)
    }

    func testRetargetBetweenFramesSamplesAtCommitTime() {
        let timeline = LoomAnimationTimeline()
        let layer = slideAndFade(on: timeline)
        timeline.advance(to: 0.1)
        XCTAssertEqual(layer.presentation.positionX, 40, accuracy: 1e-9)
        timeline.commit(at: 0.15) {
            $0.set(layer, .positionX, to: 20, timing: linear(0.2))
        }
        XCTAssertEqual(layer.presentation, LoomLayerState(positionX: 60, opacity: 0.5))
        timeline.advance(to: 0.25)
        XCTAssertEqual(layer.presentation.positionX, 40, accuracy: 1e-9)
    }

    func testCommitCoalescesEachLayerPropertyAndRendersOneAtomicBatch() throws {
        var batches = [[LoomAnimationUpdate]]()
        let timeline = LoomAnimationTimeline { updates in
            for update in updates {
                XCTAssertEqual(update.layer.presentation[update.property], update.value)
                XCTAssertEqual(update.layer.model, update.layer.presentation)
            }
            batches.append(updates)
        }
        let first = timeline.makeLayer()
        let second = timeline.makeLayer()
        var discarded = [Bool]()
        timeline.commit(at: 0) {
            $0.set(first, .positionX, to: -100) { finished in
                XCTAssertEqual(batches.count, 1)
                discarded.append(finished)
            }
            $0.set(second, .positionX, to: 40)
            $0.set(first, .opacity, to: 0.25)
            $0.set(first, .positionX, to: 12)
            XCTAssertEqual(first.model, LoomLayerState())
            XCTAssertTrue(batches.isEmpty)
        }
        XCTAssertEqual(discarded, [false])
        XCTAssertEqual(batches.count, 1)
        let batch = try XCTUnwrap(batches.first)
        XCTAssertEqual(batch.count, 3)
        XCTAssertEqual(batch.filter { $0.layer === first && $0.property == .positionX }.map(\.value), [12])
        XCTAssertEqual(batch.filter { $0.layer === first && $0.property == .opacity }.map(\.value), [0.25])
        XCTAssertEqual(batch.filter { $0.layer === second && $0.property == .positionX }.map(\.value), [40])
    }

    func testDelayAndSkippedFramesUseElapsedTimeWithoutReplayingMissedUpdates() {
        var values = [Double]()
        let timeline = LoomAnimationTimeline { values.append(contentsOf: $0.map(\.value)) }
        let layer = timeline.makeLayer(.init(positionY: 8))
        timeline.commit(at: 10) {
            $0.set(layer, .positionY, to: 24, timing: linear(0.5, delay: 0.125))
        }
        timeline.advance(to: 10.125)
        XCTAssertEqual(layer.model.positionY, 24)
        XCTAssertEqual(layer.presentation.positionY, 8)
        XCTAssertTrue(timeline.hasAnimations)
        XCTAssertTrue(values.isEmpty)
        timeline.advance(to: 10.5)
        XCTAssertEqual(layer.presentation.positionY, 20)
        timeline.advance(to: 10.25)
        XCTAssertEqual(layer.presentation.positionY, 20)
        timeline.advance(to: 12)
        XCTAssertEqual(values, [20, 24])
        XCTAssertEqual(layer.presentation, layer.model)
        XCTAssertFalse(timeline.hasAnimations)
    }

    func testSlideAndFadeAgreeAtSharedFramesAt60And120Hz() {
        let sixty = LoomAnimationTimeline()
        let faster = LoomAnimationTimeline()
        let a = slideAndFade(on: sixty)
        let b = slideAndFade(on: faster)
        for frame in 1...18 {
            sixty.advance(to: Double(frame) / 60)
            faster.advance(to: Double(frame * 2 - 1) / 120)
            faster.advance(to: Double(frame * 2) / 120)
            XCTAssertEqual(a.presentation, b.presentation, "frame \(frame)")
            XCTAssertEqual(a.presentation.positionX, 120 * Double(frame) / 18, accuracy: 1e-9)
            XCTAssertEqual(a.presentation.opacity, Double(frame) / 18, accuracy: 1e-9)
        }
        XCTAssertFalse(sixty.hasAnimations)
        XCTAssertFalse(faster.hasAnimations)
    }

    func testRetargetAtRoundedDeadlineFinishesOriginalOnce() {
        for (start, delay, duration, frame) in [(0.15, 0.1, 0.2, 27.0), (0.05, 0.56, 0.34, 57.0)] {
            let timeline = LoomAnimationTimeline()
            let layer = timeline.makeLayer()
            var results: [Bool] = []
            timeline.commit(at: start) {
                $0.set(layer, .positionX, to: 100, timing: linear(duration, delay: delay)) { results.append($0) }
            }
            timeline.advance(to: (frame - 1) / 60)
            XCTAssertTrue(results.isEmpty)
            timeline.commit(at: frame / 60) {
                $0.set(layer, .positionX, to: 20, timing: linear(0.2))
            }
            XCTAssertEqual(layer.presentation.positionX, 100)
            XCTAssertEqual(results, [true])
            timeline.advance(to: 2)
            XCTAssertEqual(results, [true])
        }
    }
}
