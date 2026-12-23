import LoomCore
import XCTest

final class KeyframeMirrorPlanTests: XCTestCase {
    private func frames(_ values: [String: [Double]], times: [Double]? = nil, repeats: Float = 1, delay: Double = 0, since: Double? = nil) -> LoomKeyframes {
        var made = LoomKeyframes(values: values, times: times, duration: 4, repeatCount: repeats, autoreverse: true, delay: delay, timing: .named("linear"))
        made.since = since
        return made
    }

    private func plan(_ k: LoomKeyframes, blur: Double = 20, opacity: Double = 1, holds: Bool = false) -> LoomKeyframeMirrorPlan {
        LoomKeyframeMirrorPlan(k, flippedSuperview: true, modelOpacity: opacity, LoomKeyframeMirrorOptions(maximumDuration: 3, maximumRepeats: 5, maximumBlur: blur, holdsLastFrame: holds))
    }

    func testTracksHaveAFixedOrderSoTheFirstOneReportsTheEnd() {
        let made = plan(frames(["blur": [0, 90], "opacity": [-1, 0.5, 3], "cornerRadius": [-4, 8], "x": [0, 10], "scale": [1, 2]]), opacity: 0.5)
        XCTAssertEqual(made.tracks.map(\.property), [.transform, .opacity, .cornerRadius, .blur])
        XCTAssertEqual(made.tracks.map(\.property.key), ["loom.mirror.transform", "loom.mirror.opacity", "loom.mirror.cornerRadius", "loom.mirror.blur"])
        XCTAssertTrue(made.tracks.allSatisfy { LoomKeyframeMirrorSampling.keys.contains($0.property.key) })
        XCTAssertEqual(made.tracks.dropFirst().map(\.samples), [.numbers([0, 0.25, 0.5]), .numbers([0, 8]), .numbers([0, 20])])
        XCTAssertNil(made.tracks[0].curveTrack)
        XCTAssertEqual(made.tracks[0].samples.count, 2)
        XCTAssertFalse(made.animatesMask)
        XCTAssertEqual(plan(frames(["rotation": [0, 90]])).tracks.first?.curveTrack, "rotation")
    }

    func testBlurNeedsAHostThatAllowsIt() {
        XCTAssertEqual(plan(frames(["blur": [0, 5]]), blur: 0).tracks, [])
    }

    func testKeyTimesApplyOnlyToTracksWithAsManyValues() {
        let made = plan(frames(["opacity": [0, 1, 0], "cornerRadius": [0, 8], "x": [0, 4, 8]], times: [0, 0.2, 1]))
        XCTAssertEqual(made.tracks.map(\.times), [[0, 0.2, 1], [0, 0.2, 1], nil])
        XCTAssertEqual(made.maskTimes(count: 3), [0, 0.2, 1])
        XCTAssertNil(made.maskTimes(count: 2))
    }

    func testTheHostLimitsLengthRepeatsAndDelay() {
        let made = plan(frames(["opacity": [0, 1]], repeats: .infinity, delay: 60))
        XCTAssertEqual(made.duration, 3)
        XCTAssertEqual(made.repeatCount, 5)
        XCTAssertTrue(made.autoreverses)
        XCTAssertTrue(made.removedWhenDone)
        XCTAssertNil(made.begin?.since)
        XCTAssertEqual(made.begin?.delay, 3)
    }

    func testWhatIsShownBeforeAndAfter() {
        let now = plan(frames(["opacity": [0, 1]]))
        XCTAssertNil(now.begin)
        XCTAssertEqual(now.fill, .none)
        let held = plan(frames(["opacity": [0, 1]]), holds: true)
        XCTAssertEqual(held.fill, .after)
        XCTAssertFalse(held.removedWhenDone)
        XCTAssertEqual(plan(frames(["opacity": [0, 1]], delay: 1)).fill, .before)
        let joined = plan(frames(["opacity": [0, 1]], since: 100), holds: true)
        XCTAssertEqual(joined.fill, .both)
        XCTAssertEqual(joined.begin?.since, 100)
        XCTAssertEqual(joined.begin?.delay, 0)
        let endless = LoomKeyframeMirrorPlan(frames(["opacity": [0, 1]], repeats: .infinity), flippedSuperview: true, modelOpacity: 1, LoomKeyframeMirrorOptions(maximumDuration: 9, maximumRepeats: .infinity))
        XCTAssertFalse(endless.removedWhenDone)
        XCTAssertEqual(endless.fill, .none)
    }

    func testAMaskAloneIsAnimatedWithoutOtherTracks() {
        let made = plan(frames(["maskWidth": [0, 40]]))
        XCTAssertTrue(made.animatesMask)
        XCTAssertEqual(made.tracks, [])
    }
}
