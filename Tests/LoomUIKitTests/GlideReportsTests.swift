#if os(iOS)
import UIKit
import LoomCore
import LoomPlatform
import XCTest
@testable import LoomUI

final class GlideReportsTests: XCTestCase {
    @MainActor
    func testFlickStreakCatchGrowthAndExpiry() throws {
        let replay: [(releaseInterval: TimeInterval, referenceContactInterval: TimeInterval,
                      referenceCatch: CGFloat, referenceRest: CGFloat, liftGap: CGFloat, restGap: CGFloat)] = [
            (0,    0,           2000,     4514,     0,        0.133),
            (0.25, 0.221565945, 3021.031, 5535,    -14.568,  -14.542),
            (0.25, 0.232481566, 4074.513, 6588.667, -61.586,  -61.651),
            (0.25, 0.230881921, 5123.410, 7886.333, -104.020, -104.063),
            (1.1,  1.085628774, 7599.711, 10113.667, -115.250, -115.118)
        ]
        let source = "Replay of the recorded streak gaps with fixed timestamps (.work/specs/e5-delta.md, .work/logs/parity.log)"

        for optsIn in [false, true] {
            var configuration = LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true)
            configuration.accumulatesFlickStreak = optsIn
            configuration.catchStop = optsIn ? .nextFrame : .presented
            configuration.integratesFlightAt120Hz = optsIn
            let fixture = try EdgeScrollTouchFixture(configuration: configuration, contentHeight: 30_000)
            fixture.view.scrollRefreshRateOverride = 60
            try XCTUnwrap(fixture.scroll.renderObject as? ScrollLayer).contentsScale = 3
            var time = 100.0
            fixture.motion.glide.now = { time }
            fixture.view.scroll(fixture.scroll, toOffset: 2000, animated: false)
            var reports: [LoomTouchReleaseReport] = []
            fixture.view.onTouchRelease = { _, report in reports.append(report) }

            for (index, flick) in replay.enumerated() {
                let release = time + flick.releaseInterval
                time += optsIn ? flick.referenceContactInterval : flick.releaseInterval
                let beforeCatch = fixture.scroll.scrollOffset.y
                var steps: [(delta: CGFloat, timestamp: CFTimeInterval)] = []
                fixture.view.onUserScrollStep = { _, delta, timestamp in steps.append((delta, timestamp)) }
                XCTAssertTrue(fixture.pan(.mayBegin, at: time))
                fixture.view.onUserScrollStep = nil
                let catchOffset = fixture.scroll.scrollOffset.y
                let liftGap = optsIn ? 0 : flick.liftGap
                XCTAssertEqual(catchOffset - flick.referenceCatch, liftGap, accuracy: 0.5, source)
                if index > 0 {
                    XCTAssertEqual(steps.count, 1)
                    let step = try XCTUnwrap(steps.first)
                    XCTAssertEqual(step.delta, catchOffset - beforeCatch, accuracy: 1e-9)
                    XCTAssertEqual(step.timestamp, time, accuracy: 1e-9)
                }
                time = release
                XCTAssertTrue(fixture.pan(.began, at: time, translation: -12, velocity: -5000))
                XCTAssertTrue(fixture.pan(.changed, at: time, translation: -24, velocity: -5000))
                XCTAssertTrue(fixture.pan(.ended, at: time, translation: -24, velocity: -5000))
                let plan = try XCTUnwrap(fixture.motion.glide.plan)
                XCTAssertEqual(plan.anchor - flick.referenceCatch - 24, liftGap, accuracy: 0.5, source)
                XCTAssertEqual(plan.rest - flick.referenceRest, optsIn ? 0 : flick.restGap, accuracy: 0.5, source)
                XCTAssertEqual(plan.finish - plan.anchorTime, 373.0 / 120, accuracy: 1.0 / 120)
            }
            XCTAssertEqual(reports.map(\.streak), [1, 2, 3, 4, 1])
            XCTAssertEqual(reports.map(\.vScale), [1, 1, 1, 1.1, 1])
        }
    }

    @MainActor
    func testFlickStreakOptInUsesDistanceBeforePanHysteresis() throws {
        for enabled in [false, true] {
            var configuration = LoomTouchScrollConfiguration()
            configuration.accumulatesFlickStreak = enabled
            let fixture = try EdgeScrollTouchFixture(configuration: configuration, contentHeight: 30_000)
            var time = 100.0
            fixture.motion.glide.now = { time }
            var reports: [LoomTouchReleaseReport] = []
            fixture.view.onTouchRelease = { _, report in reports.append(report) }
            for _ in 0..<4 {
                XCTAssertTrue(fixture.pan(.mayBegin, at: time))
                XCTAssertTrue(fixture.pan(.began, at: time, translation: -12, velocity: -5000))
                XCTAssertTrue(fixture.pan(.changed, at: time, translation: -24, velocity: -5000))
                XCTAssertTrue(fixture.pan(.ended, at: time, translation: -24, velocity: -5000))
                time += 0.25
            }
            XCTAssertEqual(reports.map(\.streak), [1, 2, 3, 4])
            XCTAssertEqual(try XCTUnwrap(reports.last).vScale, enabled ? 1.1 : 1 + 14.0 / 240, accuracy: 1e-9)
        }
    }

    @MainActor
    func testReleaseVelocityMappingUsesRecognizerWithAnAvailablePicker() throws {
        var picker = LoomTouchPanVelocity(at: .zero, time: 0)
        picker.move(to: CGPoint(x: 0, y: -24), at: 0.024)
        picker.move(to: CGPoint(x: 0, y: -72), at: 0.048)
        let picked = try XCTUnwrap(picker.value)
        XCTAssertEqual(picked.y, -1200, accuracy: 0.01)
        for mapping in [nil, .touchMove, .recognizer] as [LoomTouchScrollConfiguration.ReleaseVelocityMapping?] {
            var configuration = LoomTouchScrollConfiguration(usesScrollViewVelocityBlend: true, usesRecognizerRelativeTranslation: true)
            configuration.releaseVelocityMapping = mapping
            configuration.integratesFlightAt120Hz = true
            let fixture = try EdgeScrollTouchFixture(configuration: configuration, contentHeight: 30_000)
            let time = 100.0
            fixture.motion.glide.now = { time }
            fixture.view.scroll(fixture.scroll, toOffset: 2_000, animated: false)
            var report: LoomTouchReleaseReport?
            fixture.view.onTouchRelease = { _, release in report = release }
            for (phase, distance) in [(LoomInputEvent.Phase.began, 12.0), (.changed, 96), (.ended, 96)] {
                XCTAssertTrue(fixture.view.replayTouchScroll(in: fixture.scroll, phase: phase, translation: CGPoint(x: 0, y: -distance),
                                                             timestamp: time, velocity: CGPoint(x: 0, y: -2000), indirect: false, touchMoveVelocity: picked))
            }
            let plan = try XCTUnwrap(fixture.motion.glide.plan)
            XCTAssertEqual(plan.anchor, 2_096, accuracy: 0.5)
            XCTAssertEqual(plan.rest, mapping == .recognizer ? 3_089 : 2_690, accuracy: 0.5)
            XCTAssertEqual(plan.finish - plan.anchorTime, mapping == .recognizer ? 2.65 : 287.0 / 120, accuracy: 1.0 / 120)
            XCTAssertEqual(try XCTUnwrap(report).usedVelocity, mapping == .recognizer ? 2000 : 1200, accuracy: 0.01)
        }
    }

    @MainActor
    func testVerticalOnlyReleaseIgnoresHorizontalSpeed() throws {
        for verticalOnly in [false, true] {
            var configuration = LoomTouchScrollConfiguration()
            configuration.releaseSamplesVerticalAxisOnly = verticalOnly
            let fixture = try EdgeScrollTouchFixture(configuration: configuration)
            let time = 100.0
            fixture.motion.glide.now = { time }
            fixture.view.scroll(fixture.scroll, toOffset: 300, animated: false)
            for phase in [LoomInputEvent.Phase.began, .ended] {
                XCTAssertTrue(fixture.view.replayTouchScroll(in: fixture.scroll, phase: phase, translation: .zero,
                                                             timestamp: time, velocity: CGPoint(x: 800, y: -100), indirect: false))
            }
            XCTAssertEqual(fixture.motion.glide.plan == nil, verticalOnly)
            if verticalOnly { XCTAssertEqual(fixture.scroll.scrollOffset.y, 300, accuracy: 0.5) }
        }
    }

    @MainActor
    func testHalfFrameProbeSettlesAtEdgeAndRewindsMovingRelease() throws {
        for fraction in [nil, 0.5] as [CGFloat?] {
            var configuration = LoomTouchScrollConfiguration()
            configuration.releaseProbeFrameFraction = fraction
            let fixture = try EdgeScrollTouchFixture(configuration: configuration)
            let time = 100.0
            fixture.motion.glide.now = { time }
            XCTAssertTrue(fixture.pan(.began, at: time))
            XCTAssertTrue(fixture.pan(.changed, at: time, translation: 0.5))
            XCTAssertTrue(fixture.pan(.ended, at: time, translation: 0.5))
            XCTAssertEqual(fixture.motion.glide.plan == nil, fraction != nil)
            XCTAssertEqual(fixture.motion.glide.plan?.rest ?? fixture.scroll.scrollOffset.y, 0, accuracy: 0.5)

            fixture.view.scroll(fixture.scroll, toOffset: 300, animated: false)
            XCTAssertTrue(fixture.pan(.began, at: time, velocity: -1000))
            XCTAssertTrue(fixture.pan(.ended, at: time, velocity: -1000))
            XCTAssertEqual(try XCTUnwrap(fixture.motion.glide.plan).anchor, 300, accuracy: 1e-9)
        }
    }

    @MainActor
    func testEdgeArrivalSampleRule() throws {
        let fixture = try EdgeScrollTouchFixture()
        let (view, scroll, motion) = (fixture.view, fixture.scroll, fixture.motion)
        let now = 100.0
        motion.glide.now = { now }
        var paths: [LoomGlidePlanReport?] = []
        view.onScrollGlidePlanChanged = { _, path in paths.append(path) }
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 120, animated: false)
        XCTAssertTrue(fixture.pan(.began, at: now, velocity: -1700))
        XCTAssertTrue(fixture.pan(.ended, at: now, velocity: -1700))
        let plan = try XCTUnwrap(motion.glide.plan)
        let flight = try XCTUnwrap(plan.touchFlight)
        let sample = try XCTUnwrap(flight.samples.first { $0.offset > plan.rest + 0.5 })
        let path = try XCTUnwrap(paths.first ?? nil)
        let arrival = try XCTUnwrap(path.edgeArrival)
        XCTAssertEqual(path.kind, .release)
        XCTAssertEqual(arrival.time, sample.time, accuracy: 1e-9)
        XCTAssertEqual(arrival.velocity, sample.velocity * 1000, accuracy: 1e-9)
        motion.glide.now = { plan.finish + 0.01 }
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(paths.count, 2)
        XCTAssertNil(paths[1])
    }

    @MainActor
    func testBounceIntoLeadingEdgeMatchesRecordedArrival() throws {
        var configuration = LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true)
        configuration.integratesFlightAt120Hz = true
        let fixture = try replayBounceIntoLeadingEdge(configuration: configuration)
        let path = try XCTUnwrap(fixture.view.glidePlan(of: fixture.scroll))
        let arrival = try XCTUnwrap(path.edgeArrival)
        XCTAssertEqual(arrival.time, 0.0917, accuracy: 0.001, ".work/specs/e5-delta.md")
        XCTAssertEqual(arrival.velocity, -1555.4, accuracy: 2, ".work/specs/e5-delta.md")
        XCTAssertEqual(path.offsets.last, 0)
    }

    @MainActor
    func testBounceIntoLeadingEdgeKeepsRecordedDefaultArrival() throws {
        let configuration = LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true)
        let fixture = try replayBounceIntoLeadingEdge(configuration: configuration)
        let plan = try XCTUnwrap(fixture.motion.glide.plan)
        let flight = try XCTUnwrap(plan.touchFlight)
        XCTAssertFalse(plan.frames.releaseRelative)
        XCTAssertFalse(plan.frames.interpolates)

        let recordedFrames = LoomGlideFrames(phase: plan.frames.phase, period: 1.0 / 60)
        let recordedPlan = LoomGlidePlan(at: plan.anchorTime, from: plan.anchor, touchVelocity: flight.first.velocity,
                                        rate: flight.rate, vScale: flight.vScale, maxY: plan.maxY, clipHeight: plan.clipHeight,
                                        bounceTop: plan.bounceTop, bounceBottom: plan.bounceBottom, scale: plan.scale, frames: recordedFrames)
        let (times, offsets) = recordedPlan.samples(from: plan.anchorTime)
        let arrival = try XCTUnwrap(offsets.indices.dropFirst().first { offsets[$0] < recordedPlan.rest - 0.5 })
        let velocity = (offsets[arrival] - offsets[arrival - 1]) / (times[arrival] - times[arrival - 1])
        XCTAssertEqual(times[arrival] - plan.anchorTime, 0.0873, accuracy: 0.001, ".work/specs/e5-delta.md")
        XCTAssertEqual(velocity, -1568.5, accuracy: 2, ".work/specs/e5-delta.md")
        XCTAssertEqual(offsets.last, 0)
    }

    @MainActor
    private func replayBounceIntoLeadingEdge(configuration: LoomTouchScrollConfiguration) throws -> EdgeScrollTouchFixture {
        let fixture = try EdgeScrollTouchFixture(configuration: configuration, contentHeight: 30_000)
        try XCTUnwrap(fixture.scroll.renderObject as? ScrollLayer).contentsScale = 3
        fixture.view.scroll(fixture.scroll, toOffset: 180, animated: false)
        let time = CACurrentMediaTime()
        let recordedFramePhase = time - 0.0043667
        let clock = fixture.view.frameClock ?? LoomFrameClock(view: fixture.view)
        fixture.view.frameClock = clock
        clock.deliver(recordedFramePhase)
        XCTAssertTrue(fixture.pan(.mayBegin, at: time))
        XCTAssertTrue(fixture.pan(.began, at: time, translation: 12, velocity: 2000))
        XCTAssertTrue(fixture.pan(.changed, at: time, translation: 24, velocity: 2000))
        XCTAssertTrue(fixture.pan(.ended, at: time, translation: 24, velocity: 2000))
        return fixture
    }

    @MainActor
    func testFirstFramePhaseMatchesRecordedStreakLaunch() throws {
        for optsIn in [false, true] {
            var configuration = LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true)
            configuration.integratesFlightAt120Hz = optsIn
            let fixture = try EdgeScrollTouchFixture(configuration: configuration, contentHeight: 30_000)
            let layer = try XCTUnwrap(fixture.scroll.renderObject as? ScrollLayer)
            layer.contentsScale = 3
            let time = 100.0031
            fixture.motion.glide.now = { time }
            fixture.view.scroll(fixture.scroll, toOffset: 2000, animated: false)
            XCTAssertTrue(fixture.pan(.mayBegin, at: time))
            XCTAssertTrue(fixture.pan(.began, at: time, translation: -12, velocity: -5000))
            XCTAssertTrue(fixture.pan(.changed, at: time, translation: -24, velocity: -5000))
            XCTAssertTrue(fixture.pan(.ended, at: time, translation: -24, velocity: -5000))
            let track = try XCTUnwrap(layer.glideTrack)
            let launch = layer.content.convertTime(time, from: nil)
            XCTAssertEqual(try XCTUnwrap(track.times.first), launch, accuracy: 1e-9)
            XCTAssertEqual(track.offset(at: launch), 2024, accuracy: 0.5)
            XCTAssertEqual(track.offset(at: launch + 0.0013), optsIn ? 2030.448 : 2024, accuracy: 0.5)
            XCTAssertEqual(track.offset(at: launch + 0.018435154), optsIn ? 2114.418 : 2105.876,
                           accuracy: 0.5, ".work/specs/e5-delta.md")
        }
    }

    @MainActor
    func testNoArrivalWhenCaughtBeforeEdge() throws {
        let fixture = try EdgeScrollTouchFixture()
        let (view, scroll, motion) = (fixture.view, fixture.scroll, fixture.motion)
        var now = 100.0
        motion.glide.now = { now }
        var paths: [LoomGlidePlanReport?] = []
        view.onScrollGlidePlanChanged = { _, path in paths.append(path) }
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 300, animated: false)
        XCTAssertTrue(fixture.pan(.began, at: now, velocity: -1900))
        XCTAssertTrue(fixture.pan(.ended, at: now, velocity: -1900))
        XCTAssertNotNil((paths.first ?? nil)?.edgeArrival)
        now += 0.01
        motion.stopGlide(touching: true)
        XCTAssertEqual(paths.count, 3)
        XCTAssertEqual(paths[1]?.kind, .brake)
        XCTAssertNil(paths[1]?.edgeArrival)
        XCTAssertNil(paths[2])
    }

    @MainActor
    func testUserStepExcludesProgrammatic() throws {
        let fixture = try EdgeScrollTouchFixture()
        let (view, scroll, motion) = (fixture.view, fixture.scroll, fixture.motion)
        var now = 100.0
        motion.glide.now = { now }
        var steps: [(CGFloat, CFTimeInterval)] = []
        view.onUserScrollStep = { element, dy, time in
            XCTAssertTrue(element === scroll)
            steps.append((dy, time))
        }
        view.scroll(scroll, toOffset: 80, animated: false)
        view.applyAnchored(in: scroll, anchor: .none, insets: .init(top: 16, bottom: 8)) {}
        XCTAssertTrue(steps.isEmpty)
        XCTAssertTrue(fixture.pan(.began, at: now, velocity: -800))
        now += 0.01
        XCTAssertTrue(fixture.pan(.changed, at: now, translation: -20, velocity: -1000))
        XCTAssertEqual(steps.map(\.0), [20])
        XCTAssertEqual(steps.map(\.1), [now])
        XCTAssertTrue(fixture.pan(.ended, at: now, translation: -20, velocity: -1000))
        now += 0.02
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(steps.count, 2)
        XCTAssertGreaterThan(steps[1].0, 0)
        XCTAssertEqual(steps[1].1, now)
    }

    @MainActor
    func testReleaseReportValues() throws {
        let fixture = try EdgeScrollTouchFixture()
        fixture.motion.glide.now = { 100.02 }
        var reports: [LoomTouchReleaseReport] = []
        fixture.view.onTouchRelease = { _, report in reports.append(report) }
        XCTAssertTrue(fixture.pan(.began, at: 100, velocity: -800))
        XCTAssertTrue(fixture.pan(.changed, at: 100.01, translation: -20, velocity: -1600))
        XCTAssertTrue(fixture.pan(.ended, at: 100.02, translation: -20, velocity: -2200))
        XCTAssertEqual(reports, [.init(recognizerVelocity: 2200, usedVelocity: 1000, decelerates: true, vScale: 1, streak: 1)])
    }
}
#endif
