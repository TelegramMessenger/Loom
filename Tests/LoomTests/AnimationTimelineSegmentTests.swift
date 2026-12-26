@testable import LoomCoreAnimation
import XCTest

final class AnimationTimelineSegmentTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)
    private let cube = StrokeKeyframes.Easing(x1: 1.0 / 3, y1: 0, x2: 2.0 / 3, y2: 0)!

    func testHoldJumpsAtKeysAndDoesNotRenderDuringPlateaus() {
        var samples: [Double] = []
        let timeline = LoomAnimationTimeline { samples += $0.map(\.value) }
        let layer = timeline.makeLayer()
        var finished: [Bool] = []
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 0, timing: linear, keyframes: [
                .init(time: 0.25, value: 8), .init(time: 0.75, value: -4)
            ], segments: [.hold, .hold, .hold]) { finished.append($0) }
        }
        timeline.advance(to: 0.25.nextDown)
        XCTAssertTrue(samples.isEmpty)
        timeline.advance(to: 0.25)
        timeline.advance(to: 0.75.nextDown)
        XCTAssertEqual(samples, [8])
        timeline.advance(to: 0.75)
        timeline.advance(to: 0.99)
        XCTAssertEqual(samples, [8, -4])
        XCTAssertTrue(finished.isEmpty)
        timeline.advance(to: 1)
        XCTAssertEqual(samples, [8, -4, 0])
        XCTAssertEqual(finished, [true])
    }

    func testDelayedGlobalCurveSelectsIntervalBeforeLocalEasing() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        let timing = LoomAnimationTiming(kind: .bezier(0, 0, 0, 1), duration: 8, delay: 2)
        timeline.commit(at: 4) {
            $0.set(layer, .positionY, to: 32, timing: timing, keyframes: [
                .init(time: 0.25, value: 8), .init(time: 0.75, value: 24)
            ], segments: [.hold, .eased(cube), .linear])
        }
        timeline.advance(to: 6)
        XCTAssertEqual(layer.presentation.positionY, 0)
        timeline.advance(to: 7)
        XCTAssertEqual(layer.presentation.positionY, 10, accuracy: 1e-10)
        timeline.advance(to: 9.375)
        XCTAssertEqual(layer.presentation.positionY, 27, accuracy: 1e-10)
    }

    func testSpringRevisitsMixedSegmentsAgainstPiecewiseReference() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        let spring = LoomAnimationTiming(kind: .spring(mass: 1, stiffness: 100, damping: 0), duration: 2, delay: 0)
        let times = (0...32).map { Double($0 * $0) / 1024 }
        let frames = (1..<32).map { LoomAnimationKeyframe(time: times[$0], value: Double($0)) }
        let modes: [StrokeKeyframes.Segment] = [.hold, .eased(cube), .linear]
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 32, timing: spring, keyframes: frames,
                   segments: (0..<32).map { modes[$0 % 3] })
            $0.set(layer, .positionY, to: 32, timing: spring, keyframes: frames,
                   segments: Array(repeating: .linear, count: 32))
        }
        for tick in 1..<1000 {
            let time = Double(tick) / 500
            let x = 1 - cos(10 * time)
            let i = times.lastIndex(where: { $0 <= x && $0 < 1 }) ?? 0
            let u = (x - times[i]) / (times[i + 1] - times[i])
            let expected: Double
            switch i % 3 {
            case 0: expected = 0
            case 1: expected = min(1, u * u * u)
            default: expected = u
            }
            timeline.advance(to: time)
            XCTAssertEqual(layer.presentation.positionX, Double(i) + expected, accuracy: 1e-10)
            XCTAssertEqual(layer.presentation.positionY, Double(i) + u, accuracy: 1e-10)
        }
    }

    func testSkippedFramesRetargetFromEasedValueIntoSingleHold() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        var results: [Bool] = []
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 40, timing: linear, keyframes: [.init(time: 0.5, value: 8)],
                   segments: [.linear, .eased(cube)]) { results.append($0) }
        }
        timeline.commit(at: 0.75) {
            $0.set(layer, .positionX, to: -10, timing: linear, segments: [.hold]) { results.append($0) }
        }
        XCTAssertEqual(results, [false])
        XCTAssertEqual(layer.model.positionX, -10)
        XCTAssertEqual(layer.presentation.positionX, 12, accuracy: 1e-12)
        timeline.advance(to: 1.5)
        XCTAssertEqual(layer.presentation.positionX, 12, accuracy: 1e-12)
        timeline.advance(to: 1.75)
        XCTAssertEqual(layer.presentation.positionX, -10)
        XCTAssertEqual(results, [false, true])
    }

    func testMalformedSegmentCountsCannotDisplaceActiveTrack() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        var results: [Bool] = []
        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 64, timing: linear, segments: [.eased(cube)]) { results.append($0) }
        }
        for count in [0, 1, 3] {
            timeline.commit(at: 0.5) {
                $0.set(layer, .positionX, to: 99, timing: linear, keyframes: [.init(time: 0.5, value: 3)],
                       segments: Array(repeating: .hold, count: count)) { results.append($0) }
            }
        }
        XCTAssertEqual(results, [false, false, false])
        XCTAssertEqual(layer.model.positionX, 64)
        XCTAssertEqual(layer.presentation.positionX, 8, accuracy: 1e-12)
        timeline.advance(to: 1)
        XCTAssertEqual(results, [false, false, false, true])
    }

    func testLocalOvershootIsConstrainedOnlyForOpacity() throws {
        let curve = try XCTUnwrap(StrokeKeyframes.Easing(x1: 0, y1: 2, x2: 1, y2: 2))
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(opacity: 0))
        timeline.commit(at: 0) {
            for property in [LoomAnimationProperty.positionX, .opacity] {
                $0.set(layer, property, to: 1, timing: linear, segments: [.eased(curve)])
            }
        }
        timeline.advance(to: 0.5)
        XCTAssertEqual(layer.presentation.positionX, 1.625)
        XCTAssertEqual(layer.presentation.opacity, 1)
    }
}
