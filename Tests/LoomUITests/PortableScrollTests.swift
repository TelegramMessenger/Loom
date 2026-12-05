import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class PortableScrollTests: XCTestCase {
    @available(*, deprecated)
    func testLegacyTouchReleaseReportIsAvailableOnMacOS() {
        let report = LoomTouchReleaseReport(recognizerVelocity: 300, usedVelocity: 400, decelerates: true, vScale: 1.5, streak: 2)
        XCTAssertEqual(report.recognizerVelocity, 300)
        XCTAssertEqual(report.usedVelocity, 400)
        XCTAssertTrue(report.decelerates)
        XCTAssertEqual(report.vScale, 1.5)
        XCTAssertEqual(report.streak, 2)
        XCTAssertEqual(report, .init(recognizerVelocity: 300, usedVelocity: 400, decelerates: true, vScale: 1.5, streak: 2))
    }

    func testOptOutKeepsTrackpadMotionAndWheelStepsIdentical() throws {
        let baseline = try AnchoredListFixture(bottom: false)
        let optOut = try AnchoredListFixture(bottom: false)
        optOut.view.scrollPhysics = { _, input in input == .touch ? LoomScrollPhysicsProfile() : nil }
        optOut.view.scrollGestureShouldBegin = { _ in true }

        for fixture in [baseline, optOut] {
            XCTAssertTrue(try send(-12, phase: .began, frame: 0, to: fixture))
            XCTAssertTrue(try send(-16, phase: .changed, frame: 1, to: fixture))
        }
        XCTAssertEqual(optOut.scroll.scrollOffset, baseline.scroll.scrollOffset)
        for fixture in [baseline, optOut] {
            XCTAssertTrue(try send(0, phase: .ended, frame: 2, to: fixture))
        }
        let expected = try XCTUnwrap(baseline.view.scrollGlidePlan(of: baseline.scroll))
        let actual = try XCTUnwrap(optOut.view.scrollGlidePlan(of: optOut.scroll))
        XCTAssertEqual(actual.times, expected.times)
        XCTAssertEqual(actual.offsets, expected.offsets)

        for fixture in [baseline, optOut] {
            XCTAssertTrue(try send(-1, phase: [], frame: 3, precise: false, to: fixture))
        }
        XCTAssertEqual(optOut.scroll.scrollOffset, baseline.scroll.scrollOffset)
    }

    func testTrackpadReleaseSubscriptionPreservesNativeMomentumHandoff() throws {
        let baseline = try AnchoredListFixture(bottom: false)
        let observed = try AnchoredListFixture(bottom: false)
        var reports: [LoomScrollReleaseReport] = []
        observed.view.onScrollRelease = { _, report in reports.append(report) }

        for fixture in [baseline, observed] {
            XCTAssertTrue(try send(-12, phase: .began, frame: 0, to: fixture))
            XCTAssertTrue(try send(-16, phase: .changed, frame: 1, to: fixture))
            let before = fixture.scroll.scrollOffset
            let motion = fixture.view.layerScrollMotion
            let momentum = try event(-14, phase: [], frame: 2, momentumStart: true)
            XCTAssertTrue(motion.wheel(momentum, at: CGPoint(x: 10, y: 10), scrolling: fixture.scroll))
            XCTAssertTrue(motion.isUserDragging(fixture.scroll))
            XCTAssertNil(motion.glide.plan)
            XCTAssertEqual(fixture.scroll.scrollOffset, before)
        }
        XCTAssertTrue(reports.isEmpty)

        for fixture in [baseline, observed] {
            XCTAssertTrue(try send(0, phase: .ended, frame: 3, to: fixture))
        }
        let expected = try XCTUnwrap(baseline.view.scrollGlidePlan(of: baseline.scroll))
        let actual = try XCTUnwrap(observed.view.scrollGlidePlan(of: observed.scroll))
        XCTAssertEqual(actual.times, expected.times)
        XCTAssertEqual(actual.offsets, expected.offsets)
        XCTAssertEqual(observed.scroll.scrollOffset, baseline.scroll.scrollOffset)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.input, .precisePointer)
        XCTAssertEqual(reports.first?.decelerates, true)
    }

    func testReplayCanUseSuppliedMoveVelocityOnZeroRelease() {
        func lift(profile: LoomScrollPhysicsProfile, replay: Bool) -> LoomTouchReleaseDecision.Outcome {
            var driver = LoomTouchScrollDriver()
            let edges = LoomTouchScrollDriver.Edges(offset: 100, min: 0, max: 400, height: 200, minOpen: false, maxOpen: false,
                                                     bounceTop: true, bounceBottom: true)
            driver.begin(.init(translation: .zero, velocity: .zero, time: 1, phase: .began), edges: edges, profile: profile)
            let velocity = CGPoint(x: 0, y: -1000)
            _ = driver.move(.init(translation: CGPoint(x: 0, y: -10), velocity: .zero, time: 1.01, phase: .changed,
                                  lastMovesVelocity: velocity), edges: edges, profile: profile)
            return driver.lift(.init(translation: CGPoint(x: 0, y: -10), velocity: .zero, time: 1.02, phase: .ended,
                                     lastMovesVelocity: velocity, usesSampleTime: replay), profile: profile)
        }
        var profile = LoomScrollPhysicsProfile()
        profile.releaseVelocitySource = .suppliedLastMoves
        XCTAssertEqual(lift(profile: profile, replay: true), .stop)
        profile.zeroReleaseVelocity = .useReplayVelocitySource
        XCTAssertEqual(lift(profile: profile, replay: false), .stop)
        XCTAssertEqual(lift(profile: profile, replay: true), .decelerate(velocity: CGPoint(x: 0, y: 1), vScale: 1))
    }

    func testPrecisePointerProfileProducesReleaseAndNeutralFlight() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        var profile = LoomScrollPhysicsProfile()
        profile.flightSampleRate = 90
        profile.decelerationRate = 0.996
        profile.releaseAxis = .vertical
        profile.releaseDrive = .perFrame
        fixture.view.scrollPhysics = { _, input in input == .precisePointer ? profile : nil }

        var releases: [LoomScrollReleaseReport] = []
        var plans: [LoomGlidePlanReport?] = []
        fixture.view.onScrollRelease = { _, report in releases.append(report) }
        fixture.view.onScrollGlidePlanChanged = { _, plan in plans.append(plan) }

        XCTAssertTrue(try send(0, phase: .began, frame: 0, to: fixture))
        XCTAssertTrue(try send(-18, phase: .changed, frame: 1, to: fixture))
        XCTAssertTrue(try send(-20, phase: .changed, frame: 2, to: fixture))
        XCTAssertTrue(try send(0, phase: .ended, frame: 3, to: fixture))
        let release = try XCTUnwrap(releases.first)
        XCTAssertEqual(release.input, .precisePointer)
        XCTAssertTrue(release.decelerates)
        XCTAssertGreaterThan(release.usedVelocity, 0)
        XCTAssertEqual(release.velocityScale, 1)
        XCTAssertEqual(release.streak, 0)
        let motion = fixture.view.layerScrollMotion
        let plan = try XCTUnwrap(motion.glide.plan)
        let report = try XCTUnwrap(plans.first ?? nil)
        XCTAssertEqual(plan.touchFlight?.rate, 0.996)
        XCTAssertEqual(plan.frames.period, 1 / 90.0)
        XCTAssertEqual(report.kind, .release)
        XCTAssertEqual(report.times.first, 100)
        XCTAssertEqual(report.offsets.first, plan.anchor)
        XCTAssertTrue(fixture.view.isPerFrameScrollRelease(in: fixture.scroll))
        XCTAssertTrue(try send(-1, phase: [], frame: 4, precise: false, to: fixture))
        XCTAssertEqual(releases.count, 1)
        XCTAssertNil(plans.last ?? nil)
    }

    func testPrecisePointerCatchPublishesBrakeInLoomTime() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let motion = fixture.view.layerScrollMotion
        let layer = try XCTUnwrap(fixture.scroll.renderObject as? ScrollLayer)
        layer.content.speed = 0.5
        let apple = try XCTUnwrap(fixture.view.glideContentLayer(of: fixture.scroll))
        XCTAssertTrue(apple === layer.content)
        var profile = LoomScrollPhysicsProfile()
        profile.catchStop = .nextFrame
        fixture.view.scrollPhysics = { _, input in input == .precisePointer ? profile : nil }
        var reports: [LoomGlidePlanReport?] = []
        var applePaths: [LoomGlidePlanPath?] = []
        fixture.view.onScrollGlidePlanChanged = { _, report in reports.append(report) }
        fixture.view.onGlidePlanChanged = { _, path in applePaths.append(path) }

        XCTAssertTrue(try send(0, phase: .began, frame: 0, to: fixture))
        XCTAssertTrue(try send(-20, phase: .changed, frame: 1, to: fixture))
        XCTAssertTrue(try send(-20, phase: .changed, frame: 2, to: fixture))
        XCTAssertTrue(try send(0, phase: .ended, frame: 3, to: fixture))
        let release = try XCTUnwrap(reports.first ?? nil)
        XCTAssertEqual(release.times.first, 100)
        let localPath = try XCTUnwrap(fixture.view.glidePlan(of: fixture.scroll))
        XCTAssertEqual(localPath.times.first, layer.content.convertTime(100, from: nil))
        let callbackPath = try XCTUnwrap(applePaths.first ?? nil)
        XCTAssertEqual(callbackPath.times, localPath.times)
        XCTAssertTrue(callbackPath.content === apple)

        motion.glide.now = { 100.1 }
        let point = CGPoint(x: 10, y: 10)
        XCTAssertTrue(motion.wheel(try event(0, phase: .mayBegin, frame: 6), at: point, scrolling: fixture.scroll))
        let brake = try XCTUnwrap(reports.dropFirst().first ?? nil)
        XCTAssertEqual(brake.kind, .brake)
        XCTAssertGreaterThan(brake.id, release.id)
        XCTAssertEqual(brake.times.first, 100.1)
        XCTAssertGreaterThan(try XCTUnwrap(brake.times.last), 100.1)
        XCTAssertEqual(brake.offsets.last, fixture.scroll.scrollOffset.y)
        XCTAssertNil(reports.last ?? nil)
    }

    func testArbitrationVetoAndExtendedWheelReport() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let (view, scroll) = (fixture.view, fixture.scroll)
        var contexts: [LoomScrollGestureContext] = []
        view.scrollGestureShouldBegin = {
            contexts.append($0)
            return $0.input == .wheel
        }
        XCTAssertFalse(try send(-12, phase: .began, frame: 0, to: fixture))
        XCTAssertFalse(try send(-24, phase: .changed, frame: 1, to: fixture))
        XCTAssertFalse(try send(0, phase: .ended, frame: 2, to: fixture))
        XCTAssertFalse(view.layerScrollMotion.isUserDragging(scroll))
        XCTAssertEqual(scroll.scrollOffset.y, 0)

        view.setEdgeSlack(top: .init(persistent: 30), bottom: .init(), in: scroll)
        var steps: [CGFloat] = []
        var releases = 0
        view.onUserScrollStep = { _, delta, _ in steps.append(delta) }
        view.onScrollRelease = { _, _ in releases += 1 }
        XCTAssertTrue(try send(1, phase: [], frame: 3, precise: false, to: fixture))
        XCTAssertTrue(try send(1, phase: [], frame: 4, precise: false, to: fixture))
        XCTAssertTrue(try send(1, phase: [], frame: 5, precise: false, to: fixture))
        XCTAssertEqual(steps, [-24, -6])
        XCTAssertEqual(releases, 0)
        XCTAssertEqual(contexts.map(\.input), [.precisePointer, .wheel, .wheel, .wheel])
        XCTAssertEqual(contexts.first?.location, CGPoint(x: 10, y: 10))
        XCTAssertTrue(contexts.first?.scroll === scroll)
    }

    func testMacPanDefersOnlyWhenOptedIn() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let view = fixture.view
        let competitor = ScriptedPointerPan()
        view.addGestureRecognizer(competitor)
        competitor.begin()
        view.scrollDefersToMultiPointerPans = true
        XCTAssertFalse(try send(0, phase: .began, frame: 0, to: fixture))
        view.scrollDefersToMultiPointerPans = false
        XCTAssertTrue(try send(0, phase: .began, frame: 1, to: fixture))
        XCTAssertTrue(view.layerScrollMotion.isUserDragging(fixture.scroll))
    }

    private final class ScriptedPointerPan: NSPanGestureRecognizer {
        override var state: NSGestureRecognizer.State {
            get { .began }
            set {}
        }

        func begin() {
            if #available(macOS 27, *) { minimumNumberOfTouches = 2 }
            else { numberOfTouchesRequired = 2 }
        }
    }

    func testSizeOnlyAdapterAndBandTrimCache() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let size: LoomNativeControlMeasure = { _, width in CGSize(width: width, height: 42) }
        fixture.view.mediaMeasure = size
        XCTAssertEqual(fixture.view.mediaMeasure?(fixture.scroll, 70), CGSize(width: 70, height: 42))
        XCTAssertNil(fixture.view.mediaMeasurement)
        fixture.view.mediaMeasurement = LoomNativeControlMeasurement.sizeOnly(size)
        XCTAssertEqual(fixture.view.mediaMeasurement?(fixture.scroll, 70)?.size, CGSize(width: 70, height: 42))
        XCTAssertNil(fixture.view.mediaMeasurement?(fixture.scroll, 70)?.bandTrim)

        let cache = LoomBandTrimCache()
        cache[fixture.scroll] = 12
        XCTAssertEqual(cache[fixture.scroll], 12)
        cache[fixture.scroll] = nil
        XCTAssertNil(cache[fixture.scroll])
    }

    @discardableResult
    private func send(_ delta: Int32, phase: NSEvent.Phase, frame: Int, precise: Bool = true,
                      to fixture: AnchoredListFixture) throws -> Bool {
        let motion = fixture.view.layerScrollMotion
        motion.glide.now = { 100 }
        return motion.wheel(try event(delta, phase: phase, frame: frame, precise: precise),
                            at: CGPoint(x: 10, y: 10), scrolling: fixture.scroll)
    }

    private func event(_ delta: Int32, phase: NSEvent.Phase, frame: Int, precise: Bool = true,
                       momentumStart: Bool = false) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1,
                                      wheel1: delta, wheel2: 0, wheel3: 0))
        let nativePhase: [UInt: Int64] = [NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2,
                           NSEvent.Phase.ended.rawValue: 4, NSEvent.Phase.mayBegin.rawValue: 128]
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: nativePhase[phase.rawValue] ?? 0)
        if momentumStart { cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1) }
        cg.timestamp = CGEventTimestamp(10_000_000_000 + 16_000_000 * frame)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }
}
