#if os(iOS)
import UIKit
import XCTest
@testable import LoomUI

final class IndirectScrollTests: XCTestCase {
    @MainActor
    func testMaskUntouchedByDefault() throws {
        let fixture = try EdgeScrollTouchFixture()
        let reference = UIPanGestureRecognizer()
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, reference.allowedScrollTypesMask)
        fixture.view.refreshIndirectScrollTypes()
        XCTAssertFalse(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, reference.allowedScrollTypesMask)
    }

    @MainActor
    func testPolicySetsAllowedScrollTypes() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        XCTAssertTrue(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .all)
        fixture.view.touchScrollConfiguration = { _ in .init() }
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, UIPanGestureRecognizer().allowedScrollTypesMask)
        XCTAssertFalse(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
    }

    @MainActor
    func testMaskSetByHostIsRestoredWhenPolicyIsRemoved() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        fixture.view.scrollPan.allowedScrollTypesMask = .continuous
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .all)
        fixture.view.touchScrollConfiguration = nil
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .continuous)
    }

    @MainActor
    func testNeutralProfileUsesDistinctPreciseAndSteppedRecognizers() throws {
        let fixture = try EdgeScrollTouchFixture()
        let view = fixture.view
        view.touchScrollConfiguration = nil
        view.scrollPhysics = { _, input in input == .touch ? nil : LoomScrollPhysicsProfile() }
        XCTAssertEqual(view.scrollPan.allowedScrollTypesMask, .continuous)
        XCTAssertEqual(view.steppedScrollPan?.allowedScrollTypesMask, .discrete)
        view.scrollPhysics = nil
        XCTAssertEqual(view.scrollPan.allowedScrollTypesMask, UIPanGestureRecognizer().allowedScrollTypesMask)
        XCTAssertNil(view.steppedScrollPan)
    }

    @MainActor
    func testObserversPreserveLegacyIndirectRoutingAndFlight() throws {
        let baseline = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        let observed = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        var reports: [LoomScrollReleaseReport] = []
        var glideReports: [LoomGlidePlanReport?] = []
        observed.view.onScrollRelease = { _, report in reports.append(report) }
        observed.view.onScrollGlidePlanChanged = { [weak scroll = observed.scroll] element, report in
            XCTAssertTrue(element === scroll)
            glideReports.append(report)
        }
        observed.view.scrollGestureShouldBegin = { _ in true }
        observed.view.scrollDefersToMultiPointerPans = true
        observed.view.scrollPhysics = { _, input in input == .touch ? LoomScrollPhysicsProfile() : nil }

        for fixture in [baseline, observed] {
            XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .all)
            XCTAssertNil(fixture.view.steppedScrollPan)
            var now = 100.0
            fixture.motion.glide.now = { now }
            XCTAssertTrue(fixture.pan(.began, at: now, indirect: true))
            now = 100.016
            XCTAssertTrue(fixture.pan(.changed, at: now, translation: -20, velocity: -1800, indirect: true))
            now = 100.032
            XCTAssertTrue(fixture.pan(.ended, at: now, translation: -20, velocity: -1800, indirect: true))
            XCTAssertTrue(fixture.motion.glide.owned)
        }
        let expected = try XCTUnwrap(baseline.view.scrollGlidePlan(of: baseline.scroll))
        let actual = try XCTUnwrap(observed.view.scrollGlidePlan(of: observed.scroll))
        XCTAssertEqual(expected.kind, .release)
        XCTAssertEqual(actual.kind, expected.kind)
        XCTAssertEqual(actual.times, expected.times)
        XCTAssertEqual(actual.offsets, expected.offsets)
        XCTAssertEqual(glideReports.count, 1)
        let published = try XCTUnwrap(glideReports.first ?? nil)
        XCTAssertEqual(published.id, actual.id)
        XCTAssertEqual(published.kind, actual.kind)
        XCTAssertEqual(published.times, actual.times)
        XCTAssertEqual(published.offsets, actual.offsets)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.input, .precisePointer)
        XCTAssertEqual(reports.first?.decelerates, true)

        observed.view.scrollPhysics = { _, input in input == .wheel ? LoomScrollPhysicsProfile() : nil }
        XCTAssertEqual(observed.view.scrollPan.allowedScrollTypesMask, .continuous)
        XCTAssertEqual(observed.view.steppedScrollPan?.allowedScrollTypesMask, .discrete)
    }

    func testConfigurationMapsExplicitPolicies() throws {
        var configuration = LoomTouchScrollConfiguration(usesScrollViewVelocityBlend: true,
            indirectInput: .init(bandCoefficient: 0.8, catchesOnScrollEvent: false, skipsZeroForcedChange: false))
        let precise = try XCTUnwrap(configuration.physicsProfile(for: .precisePointer))
        XCTAssertEqual(precise.bandCoefficient, 0.8)
        XCTAssertEqual(precise.indirectCatch, .init(catchesOnScrollEvent: false, skipsZeroForcedChange: false))
        XCTAssertEqual(precise.releaseVelocitySource, .suppliedLastMoves)
        XCTAssertEqual(precise.zeroReleaseVelocity, .useReplayVelocitySource)
        XCTAssertEqual(precise.streakResetPolicy, .afterDeceleration)
        XCTAssertEqual(precise.catchFlight, .sampledFlight)
        XCTAssertEqual(precise.flightFramePhase, .displayTarget)
        XCTAssertEqual(precise.flightFrameCadence, .nativeDisplay)
        XCTAssertEqual(precise.replayFlightSampleRate, 120)
        XCTAssertNil(configuration.physicsProfile(for: .wheel))

        configuration.releaseVelocityMapping = .touchMove
        let direct = try XCTUnwrap(configuration.physicsProfile())
        XCTAssertEqual(direct.bandCoefficient, 0.55)
        XCTAssertEqual(direct.zeroReleaseVelocity, .stop)
    }

    @MainActor
    func testIndirectBandCoefficient() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        let height = fixture.scroll.frame.height
        let distance: CGFloat = 100
        func stretch(_ coefficient: CGFloat) -> CGFloat {
            -height * (1 - 1 / (1 + coefficient * distance / height))
        }
        XCTAssertEqual(fixture.view.scrollPan.numberOfTouches, 0)
        XCTAssertTrue(fixture.pan(.began, at: 100, indirect: true))
        XCTAssertTrue(fixture.pan(.changed, at: 100.01, translation: distance, indirect: true))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, stretch(0.715), accuracy: 0.001)
        let direct = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        XCTAssertTrue(direct.pan(.began, at: 100))
        XCTAssertTrue(direct.pan(.changed, at: 100.01, translation: distance))
        XCTAssertEqual(direct.scroll.scrollOffset.y, stretch(0.55), accuracy: 0.001)
    }

    func testForcedBeganFromPossibleOnly() {
        var input = LoomIndirectScrollPan(policy: .init())
        let baseline = CGPoint(x: 4, y: 15)
        XCTAssertFalse(input.forceBegin(from: .began, translation: baseline))
        XCTAssertFalse(input.forceBegin(from: .changed, translation: baseline))
        XCTAssertNil(input.forcedBaseline)
        XCTAssertTrue(input.forceBegin(from: .possible, translation: baseline))
        XCTAssertEqual(input.forcedBaseline, baseline)
        XCTAssertFalse(input.forceBegin(from: .possible, translation: .zero))
    }

    func testZeroForcedChangeSkipped() {
        var input = LoomIndirectScrollPan(policy: .init())
        let baseline = CGPoint(x: 5, y: 40)
        XCTAssertFalse(input.skipsChange(translation: .zero, velocity: 0))
        XCTAssertTrue(input.forceBegin(from: .possible, translation: baseline))
        XCTAssertTrue(input.skipsChange(translation: baseline, velocity: 0))
        XCTAssertFalse(input.skipsChange(translation: baseline, velocity: 1))
        XCTAssertFalse(input.skipsChange(translation: CGPoint(x: 6, y: 40), velocity: 0))
        var acceptsZero = LoomIndirectScrollPan(policy: .init(skipsZeroForcedChange: false))
        XCTAssertTrue(acceptsZero.forceBegin(from: .possible, translation: baseline))
        XCTAssertFalse(acceptsZero.skipsChange(translation: baseline, velocity: 0))
    }
}
#endif
