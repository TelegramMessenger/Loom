@testable import LoomCoreAnimation
import XCTest

final class AnimationTimelineSearchTests: XCTestCase {
    func testUnevenKeysAndBothImplicitEndpoints() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(positionX: -2))
        let timing = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)
        let keys = (1...63).map { i in
            LoomAnimationKeyframe(time: Double(i * i) / 4096, value: Double(i % 7))
        }
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 8, timing: timing, keyframes: keys) }
        var previous = LoomAnimationKeyframe(time: 0, value: -2)
        for key in keys + [LoomAnimationKeyframe(time: 1, value: 8)] {
            timeline.advance(to: (previous.time + key.time) / 2)
            XCTAssertEqual(layer.presentation.positionX, (previous.value + key.value) / 2)
            timeline.advance(to: key.time)
            XCTAssertEqual(layer.presentation.positionX, key.value)
            previous = key
        }
        XCTAssertFalse(timeline.hasAnimations)
    }

    func testSpringCanOvershootAndReturnToEarlierSegments() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer()
        let timing = LoomAnimationTiming(kind: .spring(mass: 1, stiffness: 100, damping: 0), duration: 1, delay: 0)
        let keys = (1...15).map { i in
            LoomAnimationKeyframe(time: Double(i) / 16, value: Double(i * i))
        }
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 256, timing: timing, keyframes: keys) }
        for i in 1...90 {
            let time = Double(i) / 100
            let x = timing.progress(at: time) * 16
            let start = min(15, x.rounded(.down))
            let expected = start * start + (x - start) * (2 * start + 1)
            timeline.advance(to: time)
            XCTAssertEqual(layer.presentation.positionX, expected, accuracy: 1e-10)
        }
    }
}
