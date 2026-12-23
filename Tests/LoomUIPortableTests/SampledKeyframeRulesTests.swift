@testable import LoomCore
@testable import LoomUI
import XCTest

final class SampledKeyframeRulesTests: XCTestCase {
    private func keyframes(_ change: (inout LoomKeyframes) -> Void = { _ in }) -> LoomKeyframes {
        var k = LoomKeyframes(values: ["opacity": [0, 1]], duration: 1)
        change(&k)
        return k
    }

    func testOnlyKeyframesWithAPlainStartAreSampled() {
        XCTAssertTrue(keyframes().canBeSampled(scrubbed: false))
        XCTAssertFalse(keyframes().canBeSampled(scrubbed: true))
        XCTAssertFalse(keyframes { $0.delay = 0.1 }.canBeSampled(scrubbed: false))
        XCTAssertTrue(keyframes { ($0.delay, $0.since) = (0.1, 3) }.canBeSampled(scrubbed: false))
        XCTAssertFalse(keyframes { $0.globalPhase = true }.canBeSampled(scrubbed: false))
        XCTAssertFalse(keyframes { $0.settle = 0.2 }.canBeSampled(scrubbed: false))
        XCTAssertFalse(keyframes { $0.lists["matrix"] = [.null, .null] }.canBeSampled(scrubbed: false))
    }

    func testLimitsCutDurationDelayAndRepeats() {
        let k = keyframes { ($0.duration, $0.delay, $0.repeatCount) = (30, 20, .infinity) }
        let cut = k.limited(duration: 10, repeats: 100)
        XCTAssertEqual([cut.duration, cut.delay, Double(cut.repeatCount)], [10, 10, 100])
        XCTAssertEqual(k.limited(duration: 600, repeats: .infinity), k)
    }

    func testStepsFollowTheirTimesOrShareTheDuration() {
        let timed = keyframes { $0.times = [0, 0.2, 0.9] }
        XCTAssertEqual(timed.stepKeys(3), [0, 0.2, 0.9, 1])
        XCTAssertEqual(timed.stepKeys(4), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(keyframes().stepKeys(2), [0, 0.5, 1])
        XCTAssertEqual(keyframes().stepKeys(0), [0])
    }

    func testOnlyASingleRunFollowsTheTimelineAboveIt() {
        XCTAssertTrue(keyframes().followsTimeline)
        XCTAssertFalse(keyframes { $0.repeatCount = 1 }.followsTimeline)
        XCTAssertFalse(keyframes { $0.autoreverse = true }.followsTimeline)
    }

    func testTheNearestTimelineAboveAnElementDrivesIt() {
        let chain = (0 ..< 4).map { Element(node: $0, kind: .zstack, scope: .empty) }
        for (parent, child) in zip(chain, chain.dropFirst()) { child.parent = parent }
        XCTAssertNil(chain[3].timelineAncestor)
        let timeline = LoomKeyframeTimeline(since: 0, from: 0, to: 1, duration: 1, curve: .named("linear"))
        for index in [0, 1, 3] { chain[index].storedStyle.keyframes = keyframes { $0.timeline = timeline } }
        chain[2].storedStyle.keyframes = keyframes()
        XCTAssertTrue(chain[3].timelineAncestor === chain[1])
        XCTAssertTrue(chain[1].timelineAncestor === chain[0])
        XCTAssertNil(chain[0].timelineAncestor)
    }
}
