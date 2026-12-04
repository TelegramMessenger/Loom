#if os(iOS)
import LoomCore
import LoomPlatform
import UIKit
import XCTest
@testable import LoomUI

final class ScrollReleaseTests: XCTestCase {
    private static let document = """
    state offset = 0.0
    ScrollView(offset: $offset) {
        Rect().frame(width: 300, height: 1500).fill("#2481cc")
    }.frame(width: 300, height: 400).id("list")
    """

    func testTouchReleaseGlidesToTheHostTarget() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.speed = CGPoint(x: 0, y: -900)
        let motion = host.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        defer { motion.glide.now = nil }
        var releases = 0
        host.view.targetForScrollRelease = { element, velocity, projected in
            releases += 1
            XCTAssertTrue(element === scroll)
            XCTAssertEqual(velocity, 900)
            XCTAssertGreaterThan(projected, 140)
            return 140
        }

        host.view.scroll(scroll, toOffset: 60, animated: false)
        XCTAssertEqual(releases, 0)
        pan.state = .began
        host.view.panned(pan)
        pan.state = .ended
        host.view.panned(pan)
        XCTAssertEqual(releases, 1)
        XCTAssertEqual(scroll.scrollOffset.y, 60)
        let plan = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(plan.rest, 140)
        XCTAssertGreaterThan(plan.finish, now)

        now = plan.finish + 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertEqual(host.view.runtime.value(of: "offset")?.asFiniteDouble, 140)
        XCTAssertFalse(motion.glide.owned)
    }

    func testStationaryTouchReleaseCanSnap() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        host.view.scroll(scroll, toOffset: 60, animated: false)
        host.view.targetForScrollRelease = { _, velocity, projected in
            XCTAssertEqual(velocity, 0)
            XCTAssertEqual(projected, 60)
            return 0
        }

        pan.state = .began
        host.view.panned(pan)
        pan.state = .ended
        host.view.panned(pan)
        let plan = try XCTUnwrap(host.view.layerScrollMotion.glide.plan)
        XCTAssertEqual(plan.rest, 0)
        XCTAssertGreaterThan(plan.finish, plan.anchorTime)
    }

    func testCancelledTouchDoesNotRequestATarget() throws {
        let host = try LoomHost(Self.document)
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        host.view.targetForScrollRelease = { _, _, _ in
            XCTFail("A cancellation must not request a release target")
            return 140
        }
        pan.state = .began
        host.view.panned(pan)
        pan.state = .cancelled
        host.view.panned(pan)
    }

    func testLatePanCancellationDoesNotInterruptProgrammaticSettle() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = host.view.layerScrollMotion
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.state = .began
        host.view.panned(pan)
        XCTAssertTrue(motion.tracking)
        motion.place(scroll, -40)

        host.view.cancelUserScroll(in: scroll)
        XCTAssertFalse(motion.tracking)
        XCTAssertEqual(scroll.scrollOffset.y, -40)
        var settled: Bool?
        host.view.scroll(scroll, toOffset: 0, animated: true, duration: 0.1) { settled = $0 }
        let key = try XCTUnwrap(layer.content.animationKeys()?.first { $0.hasPrefix(ScrollLayer.residualPrefix) })
        XCTAssertEqual(layer.content.animation(forKey: key)?.duration, 0.1)

        pan.travel.y = -25
        pan.state = .cancelled
        host.view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertNotNil(layer.content.animation(forKey: key))
        XCTAssertFalse(motion.glide.owned)
        waitUntil { settled != nil && abs(host.view.visualScrollOffset(of: scroll).y) < 0.5 }
        XCTAssertEqual(settled, true)
    }

    func testNilTargetLeavesStationaryAndOverscrolledReleasesUnchanged() throws {
        func release(at offset: CGFloat, withHook: Bool) throws -> LoomGlidePlan? {
            let host = try LoomHost(Self.document)
            let scroll = try XCTUnwrap(host.view.element(id: "list"))
            var calls = 0
            if withHook {
                host.view.targetForScrollRelease = { _, velocity, _ in
                    calls += 1
                    XCTAssertEqual(velocity, 900)
                    return nil
                }
            }
            let plan = performRelease(host, scroll, offset: offset, velocity: 900)
            XCTAssertEqual(calls, withHook ? 1 : 0)
            return plan
        }

        XCTAssertNil(try release(at: 60, withHook: false))
        XCTAssertNil(try release(at: 60, withHook: true))
        let original = try XCTUnwrap(release(at: -40, withHook: false))
        let declined = try XCTUnwrap(release(at: -40, withHook: true))
        XCTAssertEqual(declined.rest, original.rest)
        XCTAssertEqual(declined.initialVelocity, original.initialVelocity)
        XCTAssertEqual(declined.finish - declined.anchorTime, original.finish - original.anchorTime, accuracy: 0.000001)
        XCTAssertEqual(declined.offset(at: declined.anchorTime + 0.1), original.offset(at: original.anchorTime + 0.1))
    }

    func testFartherTargetPreservesReleaseVelocity() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        host.view.targetForScrollRelease = { _, _, projected in
            XCTAssertLessThan(projected, 400)
            return 400
        }
        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 60, velocity: 900))
        XCTAssertEqual(plan.rest, 400)
        XCTAssertEqual(try XCTUnwrap(plan.momentum).velocity(at: 0), 900, accuracy: 0.000001)
    }

    func testReleaseTargetsSettleWithinScrollBounds() throws {
        for (offset, velocity, target) in [(CGFloat(-40), CGFloat(0), CGFloat(0)), (60, 900, 10_000)] {
            let host = try LoomHost(Self.document)
            let scroll = try XCTUnwrap(host.view.element(id: "list"))
            let motion = host.view.layerScrollMotion
            var now = CACurrentMediaTime()
            motion.glide.now = { now }
            defer { motion.glide.now = nil }
            host.view.targetForScrollRelease = { element, _, _ in
                if target == 0 {
                    XCTAssertLessThan(element.scrollOffset.y, 0)
                }
                return target
            }
            let plan = try XCTUnwrap(performRelease(host, scroll, offset: offset, velocity: velocity))
            let rest = min(target, plan.maxY)
            XCTAssertEqual(plan.rest, rest)
            now = plan.finish + 0.01
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(scroll.scrollOffset.y, rest)
        }
    }

    func testOptInSlowReleaseSnapsOnTheAnimatedScrollCurve() throws {
        for (offset, target) in [(CGFloat(69), CGFloat(0)), (70, 140), (139, 140), (140, 140)] {
            let host = try LoomHost(Self.document)
            let scroll = try XCTUnwrap(host.view.element(id: "list"))
            let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
            let motion = host.view.layerScrollMotion
            var now = CACurrentMediaTime()
            motion.glide.now = { now }
            host.view.touchScrollConfiguration = { $0 === scroll ? LoomTouchScrollConfiguration() : nil }
            var releases = 0
            host.view.targetForScrollRelease = { _, velocity, projected in
                releases += 1
                XCTAssertEqual(velocity, 0)
                XCTAssertEqual(projected, offset)
                return projected < 70 ? 0 : projected < 140 ? 140 : nil
            }
            let plan = performRelease(host, scroll, offset: offset, velocity: 200)
            XCTAssertEqual(releases, 1)
            XCTAssertNil(host.view.momentum)
            if offset == target {
                XCTAssertNil(plan)
            } else {
                let flight = try XCTUnwrap(plan)
                let issued = try XCTUnwrap(layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
                let arrival = try XCTUnwrap(issued.keyTimes?.dropLast().last).doubleValue * issued.duration
                XCTAssertEqual(flight.rest, target)
                XCTAssertEqual(flight.anchor, offset)
                XCTAssertEqual(flight.initialVelocity, 0)
                XCTAssertEqual(flight.finish - flight.anchorTime, 0.3, accuracy: 1e-8)
                XCTAssertEqual(arrival, 0.3, accuracy: 1e-8)
                for fraction in [0.25, 0.5, 0.75] {
                    let wave = sin(.pi * fraction / 2)
                    let expected = offset + (target - offset) * wave * wave
                    let t = flight.anchorTime + 0.3 * fraction
                    XCTAssertEqual(flight.offset(at: t), expected, accuracy: 1e-8)
                }
                now = flight.finish
                XCTAssertTrue(motion.tickGlide())
            }
            XCTAssertEqual(scroll.scrollOffset.y, target)
        }
    }

    func testOptInRetargetReversesLiftVelocityAndSuppressesSyntheticMomentum() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(decelerationRate: .fast) }
        host.view.targetForScrollRelease = { _, velocity, projected in
            XCTAssertEqual(velocity, 900, accuracy: 1e-6)
            XCTAssertGreaterThan(projected, 120)
            return 0
        }
        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 120, velocity: 900))
        let rate = UIScrollView.DecelerationRate.fast.rawValue
        let liftVelocity = -(120 * (1 - rate) / rate + 0.01)
        let duration = log(0.01 / abs(liftVelocity)) / log(rate) / 1000
        XCTAssertEqual(plan.initialVelocity, liftVelocity * 1000, accuracy: 1e-8)
        XCTAssertEqual(plan.finish - plan.anchorTime, duration, accuracy: 1e-8)
        XCTAssertEqual(plan.touchFlight?.rate, rate)
        XCTAssertEqual(plan.rest, 0)
        XCTAssertNil(host.view.momentum)
        XCTAssertFalse(host.view.layerScrollMotion.trackpadDirty)
        XCTAssertNil(host.view.layerScrollMotion.trackpad)
        let end = LoomInputEvent(type: .scrollWheel, locationInWindow: .zero, timestamp: plan.anchorTime, window: host.window, momentumPhase: .ended)
        XCTAssertTrue(host.view.layerScrollMotion.absorbSystemMomentum(end))
        XCTAssertTrue(host.view.layerScrollMotion.glide.owned)
    }

    func testOptInSlowReleasePastAnEdgeSpringsBackWithAHostTarget() throws {
        for overshoot: CGFloat in [-20, 20] {
            let host = try LoomHost(Self.document)
            let view = host.view
            let scroll = try XCTUnwrap(view.element(id: "list"))
            let motion = view.layerScrollMotion
            var now = 10.0
            motion.glide.now = { now }
            view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
            let edge = overshoot < 0 ? 0 : scroll.maxScrollOffset
            var requestedTarget = false
            view.targetForScrollRelease = { _, velocity, projected in
                requestedTarget = true
                XCTAssertEqual(velocity, 0)
                XCTAssertEqual(projected, edge)
                return edge
            }

            let plan = try XCTUnwrap(performRelease(host, scroll, offset: edge + overshoot, velocity: 200))
            XCTAssertTrue(requestedTarget)
            XCTAssertEqual(plan.anchor, edge + overshoot, accuracy: 1e-8)
            XCTAssertEqual(plan.bounceTime, plan.anchorTime)
            XCTAssertNil(plan.touchFlight?.scrollStart)
            XCTAssertEqual(plan.offset(at: plan.anchorTime + 0.05), edge + overshoot * pow(0.99, 50), accuracy: 1e-8)
            now = plan.finish
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(scroll.scrollOffset.y, edge)
        }
    }

    func testSlowSnapKeepsItsCurveClockWhenTheBoundsChange() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        view.layerScrollMotion.glide.now = { 10 }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        view.targetForScrollRelease = { _, _, _ in 140 }
        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 70, velocity: 0))
        let now = 10.075
        let rebased = plan.translated(by: 12, maxY: plan.maxY + 100, at: now)
        XCTAssertEqual(rebased.anchor, plan.offset(at: now) + 12, accuracy: 1e-8)
        XCTAssertEqual(rebased.offset(at: 10.15), plan.offset(at: 10.15) + 12, accuracy: 1e-8)
        XCTAssertEqual(rebased.finish, plan.finish)
        XCTAssertEqual(rebased.rest, 152)
        let clipped = plan.translated(by: -145, maxY: plan.maxY, at: now)
        XCTAssertEqual(clipped.anchor, plan.offset(at: now) - 145, accuracy: 1e-8)
        XCTAssertEqual(clipped.finish, plan.finish)
        XCTAssertEqual(clipped.rest, 0)
    }

    func testOptInCoastReadsBouncePolicyOnEveryFrame() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let motion = host.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let old = try XCTUnwrap(performRelease(host, scroll, offset: scroll.maxScrollOffset - 40, velocity: 1200))
        XCTAssertTrue(old.bounceBottom)
        host.view.scrollBounces = false
        now += 0.01
        XCTAssertTrue(motion.tickGlide())
        let updated = try XCTUnwrap(motion.glide.plan)
        XCTAssertFalse(updated.bounceBottom)
        XCTAssertEqual(updated.rest, scroll.maxScrollOffset)
        XCTAssertTrue(updated.samples(from: now).offsets.allSatisfy { $0 <= scroll.maxScrollOffset })
        now = updated.finish
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset)
        XCTAssertFalse(motion.glide.owned)
    }

    func testUIKitTouchBandUsesTheEntireFingerTranslationAndReturnsOnCancel() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let motion = host.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        host.view.touchScrollConfiguration = { $0 === scroll ? LoomTouchScrollConfiguration() : nil }
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.state = .began
        host.view.panned(pan)
        pan.state = .changed
        pan.travel.y = 30
        host.view.panned(pan)
        pan.travel.y = 50
        host.view.panned(pan)
        let viewport = scroll.frame.height
        let expected = -viewport * (1 - 1 / (1 + 0.55 * 80 / viewport))
        XCTAssertEqual(scroll.scrollOffset.y, expected, accuracy: 1e-6)
        host.view.targetForScrollRelease = { _, _, _ in
            XCTFail("A canceled drag must not request a target")
            return 140
        }
        pan.state = .cancelled
        host.view.panned(pan)
        let flight = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(flight.rest, 0)
        now = flight.finish
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testOptInPanSubtractsTheRecognizersStartingHysteresis() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        host.view.scroll(scroll, toOffset: 100, animated: false)
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.state = .began
        pan.travel.y = -14
        host.view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 104)
        pan.state = .changed
        pan.travel.y = -20
        host.view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 124)
    }

    func testVerticalPanMovesAtRecognitionWithoutCountingHysteresisTwice() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 300, height: 62).id("row")
                    .reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
                Rect().frame(width: 300, height: 1200)
            }
        }.frame(width: 300, height: 400).id("list")
        """)
        let view = host.view
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let row = try host.frame(of: "row")
        let origin = CGPoint(x: row.midX, y: row.midY)
        XCTAssertNotNil(view.revealElement(at: origin))

        let pan = ScriptedPan()
        pan.physicalOrigin = origin
        pan.start = view.convert(CGPoint(x: origin.x, y: origin.y - 10), to: nil)
        pan.travel.y = -4
        pan.state = .began
        view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 4)
        XCTAssertNil(view.revealSession)
        pan.state = .changed
        pan.travel.y = -20
        view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 24)
    }

    func testNearProjectionKeepsTheNaturalGlideAndLargerOverridesKeepTheRate() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let motion = view.layerScrollMotion
        motion.glide.now = { 10 }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }

        view.targetForScrollRelease = { _, _, projected in projected + 0.5 }
        let near = try XCTUnwrap(performRelease(host, scroll, offset: 100, velocity: 900))
        XCTAssertNil(near.touchFlight?.target)
        XCTAssertEqual(near.initialVelocity, 900, accuracy: 1e-8)
        motion.stopGlide(touching: true)

        view.targetForScrollRelease = { _, _, projected in projected }
        let edge = try XCTUnwrap(performRelease(host, scroll, offset: scroll.maxScrollOffset - 40, velocity: 1200))
        XCTAssertNil(edge.touchFlight?.target)
        XCTAssertNotNil(edge.bounceTime)
        motion.stopGlide(touching: true)

        view.targetForScrollRelease = { _, _, _ in 140 }
        let snap = try XCTUnwrap(performRelease(host, scroll, offset: 70, velocity: -900))
        XCTAssertEqual(snap.touchFlight?.rate, UIScrollView.DecelerationRate.normal.rawValue)
        XCTAssertEqual(snap.rest, 140)
        XCTAssertGreaterThan(snap.initialVelocity, 0)
    }

    func testScrollViewVelocityBlendIsSelectedPerScroll() throws {
        for useBlend in [false, true] {
            let host = try LoomHost(Self.document)
            let view = host.view
            let scroll = try XCTUnwrap(view.element(id: "list"))
            let motion = view.layerScrollMotion
            motion.glide.now = { 10 }
            view.touchScrollConfiguration = { $0 === scroll ? LoomTouchScrollConfiguration(usesScrollViewVelocityBlend: useBlend) : nil }
            let pan = ScriptedPan()
            pan.start = view.convert(CGPoint(x: 150, y: 200), to: nil)
            pan.speed.y = -600
            pan.scrollViewSpeed = CGPoint(x: 0, y: -1000)
            pan.state = .began
            view.panned(pan)
            pan.state = .ended
            view.panned(pan)
            let glide = try XCTUnwrap(motion.glide.plan)
            XCTAssertEqual(glide.initialVelocity, useBlend ? 1000 : 600, accuracy: 1e-8)
        }
    }

    func testGrowingContentMidBounceKeepsTheIssuedOffsetContinuous() throws {
        let host = try LoomHost(Self.document)
        let scroll = try XCTUnwrap(host.view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = host.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let flight = try XCTUnwrap(performRelease(host, scroll, offset: scroll.maxScrollOffset - 30, velocity: 1200))
        let bounce = try XCTUnwrap(flight.bounceTime)
        now = flight.frames.frame(flight.frames.nearestIndex(to: bounce + 0.1))
        XCTAssertTrue(motion.tickGlide())
        let before = try XCTUnwrap(layer.glideTrack).offset(at: layer.content.convertTime(now, from: nil))
        let pixel = 1 / host.window.screen.scale

        scroll.contentSize.height += 100
        motion.rebaseGlide(scroll, layer, by: 0)
        let rebuilt = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(rebuilt.anchorTime, now)
        XCTAssertEqual(rebuilt.anchor, before, accuracy: pixel)
        XCTAssertTrue(motion.tickGlide())
        let after = try XCTUnwrap(layer.glideTrack).offset(at: layer.content.convertTime(now, from: nil))
        XCTAssertEqual(after, before, accuracy: pixel)
    }

    func testNilTouchProfilePreservesDefaultBakedSampleBytes() throws {
        func bytes(profile: ((Element) -> LoomTouchScrollConfiguration?)?) throws -> [UInt64] {
            let host = try LoomHost(Self.document)
            host.view.touchScrollConfiguration = profile
            let scroll = try XCTUnwrap(host.view.element(id: "list"))
            host.view.layerScrollMotion.glide.now = { 10 }
            let plan = try XCTUnwrap(performRelease(host, scroll, offset: -40, velocity: 0))
            XCTAssertNotNil(plan.momentum)
            let samples = plan.samples(from: 10, until: 10.06)
            return (samples.times + samples.offsets.map(Double.init)).map(\.bitPattern)
        }
        XCTAssertEqual(try bytes(profile: nil), try bytes(profile: { _ in nil }))
    }

    private func performRelease(_ host: LoomHost, _ scroll: Element, offset: CGFloat, velocity: CGFloat) -> LoomGlidePlan? {
        let motion = host.view.layerScrollMotion
        motion.place(scroll, offset)
        let pan = ScriptedPan()
        pan.start = host.view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.speed = CGPoint(x: 0, y: -velocity)
        pan.state = .began
        host.view.panned(pan)
        pan.state = .ended
        host.view.panned(pan)
        return motion.glide.plan
    }
}
#endif
