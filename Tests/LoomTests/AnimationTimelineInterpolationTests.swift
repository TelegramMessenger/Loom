@testable import LoomCoreAnimation
import XCTest

final class AnimationTimelineInterpolationTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)

    func testBasicTrackInterpolatesOppositeFiniteExtremes() {
        let timeline = LoomAnimationTimeline()
        let limit = Double.greatestFiniteMagnitude
        let layer = timeline.makeLayer(.init(positionX: -limit))
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: limit, timing: linear) }
        timeline.advance(to: 0.5)
        XCTAssertEqual(layer.presentation.positionX, 0)
        timeline.advance(to: 1)
        XCTAssertEqual(layer.presentation.positionX, limit)
    }

    func testKeyframesReturnToStartingValueThroughUnequalSegments() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(positionX: 2))
        var completions = [Bool]()
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 2, timing: linear, keyframes: [
                .init(time: 0.25, value: 12), .init(time: 0.75, value: -4)
            ]) { completions.append($0) }
        }
        let samples: [(Double, Double)] = [(0.125, 7), (0.25, 12), (0.5, 4), (0.75, -4), (0.875, -1)]
        for (time, value) in samples {
            timeline.advance(to: time)
            XCTAssertEqual(layer.presentation.positionX, value, "time \(time)")
            XCTAssertEqual(layer.model.positionX, 2)
            XCTAssertTrue(completions.isEmpty)
        }
        timeline.advance(to: 1)
        XCTAssertEqual(layer.presentation.positionX, 2)
        XCTAssertEqual(completions, [true])
    }

    func testBezierMapsElapsedTimeBeforeSelectingKeyframeSegment() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        let curve = LoomAnimationTiming(kind: .bezier(0, 0, 0, 1), duration: 1, delay: 0)
        timeline.commit(at: 0) {
            $0.set(layer, .positionY, to: 10, timing: curve, keyframes: [.init(time: 0.25, value: 4)])
        }
        timeline.advance(to: 0.125)
        XCTAssertEqual(layer.presentation.positionY, 6, accuracy: 0.001)
        timeline.advance(to: 0.421875)
        XCTAssertEqual(layer.presentation.positionY, 8.75, accuracy: 0.001)
    }

    func testSpringFirstPeakOvershootsPositionAndClampsOpacity() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(opacity: 0))
        let spring = LoomAnimationTiming(kind: .spring(mass: 1, stiffness: 25, damping: 6), duration: 2, delay: 0)
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 1, timing: spring)
            $0.set(layer, .opacity, to: 1, timing: spring)
        }
        timeline.advance(to: .pi / 4)
        XCTAssertEqual(layer.presentation.positionX, 1.094780224842155, accuracy: 1e-12)
        XCTAssertEqual(layer.presentation.opacity, 1)
        timeline.advance(to: 2)
        XCTAssertEqual(layer.presentation, LoomLayerState(positionX: 1))
        XCTAssertFalse(timeline.hasAnimations)
    }

    func testOpacityClampsModelAndPresentedKeyframes() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(opacity: 0.5))
        timeline.commit(at: 0) {
            $0.set(layer, .opacity, to: 2, timing: linear, keyframes: [.init(time: 0.5, value: -1)])
        }
        XCTAssertEqual(layer.model.opacity, 1)
        timeline.advance(to: 0.5)
        XCTAssertEqual(layer.presentation.opacity, 0)
        timeline.advance(to: 1)
        XCTAssertEqual(layer.presentation.opacity, 1)
    }

    func testInvalidWritesLeaveRunningAnimationIntact() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 8, timing: linear) }
        let middle = LoomAnimationKeyframe(time: 0.5, value: 3)
        let invalid: [(Double, [LoomAnimationKeyframe])] = [
            (.nan, []), (.infinity, []), (9, [.init(time: 0, value: 2)]),
            (9, [.init(time: 1, value: 2)]), (9, [.init(time: .nan, value: 2)]),
            (9, [.init(time: 0.4, value: -.infinity)]), (9, [middle, middle]),
            (9, [middle, .init(time: 0.25, value: 4)])
        ]
        for (value, frames) in invalid {
            var completions = [Bool]()
            timeline.commit(at: 0.25) {
                $0.set(layer, .positionX, to: value, timing: linear, keyframes: frames) { completions.append($0) }
            }
            XCTAssertEqual(completions, [false], "value \(value), frames \(frames)")
            XCTAssertEqual(layer.model.positionX, 8)
            XCTAssertEqual(layer.presentation.positionX, 2)
        }
        timeline.advance(to: 1)
        XCTAssertEqual(layer.presentation.positionX, 8)
    }

    func testInvalidSpringParametersDoNotCancelActiveMotion() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        var results: [Bool] = []
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 8, timing: linear) }
        let invalid: [LoomAnimationTiming] = [
            .spring(response: 0.5, bounce: .infinity), .spring(response: .nan, bounce: 0),
            .spring(response: 0.5, bounce: 0, delay: -.infinity)
        ]
        for timing in invalid {
            timeline.commit(at: 0.25) {
                $0.set(layer, .positionX, to: 9, timing: timing) { results.append($0) }
            }
            XCTAssertEqual(layer.model.positionX, 8)
            XCTAssertEqual(layer.presentation.positionX, 2)
        }
        XCTAssertEqual(results, [false, false, false])
        timeline.advance(to: 1)
        XCTAssertEqual(layer.presentation.positionX, 8)
    }
}
