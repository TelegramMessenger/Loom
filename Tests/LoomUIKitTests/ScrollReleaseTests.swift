#if os(iOS)
import LoomCore
import LoomPlatform
import UIKit
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class ScrollReleaseTests: XCTestCase {
    private static let document = """
    state offset = 0.0
    ScrollView(offset: $offset) {
        Rect().frame(width: 300, height: 1500).fill("#2481cc")
    }.frame(width: 300, height: 400).id("list")
    """

    func testDefaultGlideCallbackReportsTrackRemovalAtNaturalRest() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let motion = view.layerScrollMotion
        var now = 100.0
        motion.glide.now = { now }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        XCTAssertFalse(view.reportsGlidePlansOnly)
        var isGliding: [Bool] = []
        view.onGlidePath = { [weak view] element in isGliding.append(view?.glidePath(of: element) != nil) }
        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 120, velocity: 900))
        XCTAssertEqual(isGliding, [true])

        now = plan.finish + 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(isGliding, [true, false])
        XCTAssertNil(view.glidePlan(of: scroll))
    }

    func testReleasePlanIsPublishedOnceAcrossLookaheadAndRevisedOnRetargetAndBrake() throws {
        let host = try LoomHost("""
        ScrollView {
            List(spacing: 0) {
                for row in range(0, 160) key row { Rect().frame(height: 60).fillWidth() }
            }
        }.fillWidth().fillHeight().id("list")
        """)
        let view = host.view
        view.runtime.rowHeightHint = { _, _ in 60 }
        view.updateNow()
        view.reportsGlidePlansOnly = true
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let motion = view.layerScrollMotion
        var now = 100.0
        motion.glide.now = { now }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        var reports: [LoomGlidePlanPath] = []
        view.onGlidePath = { [weak view] element in
            guard let path = view?.glidePlan(of: element) else { return XCTFail("Missing reported plan") }
            reports.append(path)
        }

        let plan = try XCTUnwrap(performRelease(host, scroll, offset: scroll.maxScrollOffset - 820, velocity: 2400))
        let release = try XCTUnwrap(reports.first)
        XCTAssertEqual(release.kind, .release)
        XCTAssertEqual(release.offsets.last, plan.rest)
        let initialTrackEnd = try XCTUnwrap(view.glidePath(of: scroll)?.times.last)
        XCTAssertGreaterThan(try XCTUnwrap(release.times.last), initialTrackEnd)
        let issueCount = view.glideIssues
        for elapsed in [0.05, 0.13, 0.23] {
            now = plan.anchorTime + elapsed
            XCTAssertTrue(motion.tickGlide())
        }
        XCTAssertGreaterThan(view.glideIssues, issueCount + 1)
        XCTAssertEqual(reports.map(\.id), [release.id])
        XCTAssertEqual(view.glidePlan(of: scroll)?.times, release.times)

        view.scrollBounces = false
        now += 0.02
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(reports.map(\.kind), [.release, .retarget])
        let retarget = try XCTUnwrap(reports.last)
        XCTAssertNotEqual(retarget.id, release.id)
        XCTAssertEqual(retarget.offsets.last, motion.glide.plan?.rest)

        motion.stopGlide(touching: true)
        XCTAssertEqual(reports.map(\.kind), [.release, .retarget, .brake])
        let brake = try XCTUnwrap(reports.last)
        XCTAssertNotEqual(brake.id, retarget.id)
        XCTAssertEqual(brake.offsets, [scroll.scrollOffset.y])
        XCTAssertEqual(brake.times.count, 1)
        XCTAssertNil(view.glidePath(of: scroll))
    }

    func testKeyedInsertionAboveTheViewportRepublishesTheShiftedGlide() throws {
        let host = try LoomHost("""
        state rows = range(0, 160)
        ScrollView {
            List(spacing: 0) {
                for row in rows key row { Rect().frame(height: 60).fillWidth() }
            }
        }.fillWidth().fillHeight().id("list")
        """)
        let view = host.view
        view.runtime.rowHeightHint = { _, _ in 60 }
        view.reportsGlidePlansOnly = true
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        var now = 100.0
        motion.glide.now = { now }
        var reports: [LoomGlidePlanPath] = []
        view.onGlidePath = { [weak view] element in
            guard let path = view?.glidePlan(of: element) else { return XCTFail("Missing reported plan") }
            reports.append(path)
        }
        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 540, velocity: 1600))
        now = plan.anchorTime + 0.17
        XCTAssertTrue(motion.tickGlide())
        let release = try XCTUnwrap(view.glidePlan(of: scroll))
        let before = scroll.scrollOffset.y
        let maximum = scroll.maxScrollOffset
        let pixel = 1 / max(1, layer.contentsScale)

        view.runtime.setKeyedListSnapshot("rows", .list((-1..<159).map(Value.int)))
        view.updateNow()

        XCTAssertEqual(scroll.maxScrollOffset, maximum, accuracy: pixel)
        XCTAssertEqual(scroll.scrollOffset.y, before + 60, accuracy: pixel)
        XCTAssertEqual(reports.map(\.kind), [.release, .retarget])
        let shifted = try XCTUnwrap(view.glidePlan(of: scroll))
        XCTAssertNotEqual(shifted.id, release.id)
        XCTAssertEqual(reports.last?.id, shifted.id)
        let running = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(running.rest, plan.rest + 60, accuracy: pixel)
        XCTAssertEqual(shifted.offsets.dropFirst(), running.samples(from: now).offsets.dropFirst())
        let track = try XCTUnwrap(layer.glideTrack)
        let start = try XCTUnwrap(shifted.times.first)
        let presented = track.offset(at: start) + track.position - layer.content.position.y
        XCTAssertEqual(try XCTUnwrap(shifted.offsets.first), presented, accuracy: pixel)
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(reports.map(\.id), [release.id, shifted.id])
    }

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

    func testStoppedOverscrollHonorsAnInBoundsTargetOnOneFlight() throws {
        for atTop in [true, false] {
            let host = try LoomHost(Self.document)
            let view = host.view
            let scroll = try XCTUnwrap(view.element(id: "list"))
            let motion = view.layerScrollMotion
            var now = 10.0
            motion.glide.now = { now }
            let edge = atTop ? 0 : scroll.maxScrollOffset
            let offset = edge + (atTop ? -20 : 20)
            let target = edge + (atTop ? 96 : -96)
            view.touchScrollConfiguration = { _ in
                LoomTouchScrollConfiguration(shouldStopRelease: { velocity in
                    XCTAssertEqual(velocity, 650, accuracy: 1e-8)
                    return true
                })
            }
            view.targetForScrollRelease = { _, velocity, projection in
                XCTAssertEqual(velocity, 0)
                XCTAssertEqual(projection, edge)
                return target
            }

            let plan = try XCTUnwrap(performRelease(host, scroll, offset: offset, velocity: 650))
            XCTAssertEqual(plan.anchor, offset, accuracy: 1e-8)
            XCTAssertEqual(plan.rest, target)
            XCTAssertNil(plan.bounceTime)
            XCTAssertEqual(plan.finish - plan.anchorTime, 0.3, accuracy: 1e-8)
            now = plan.anchorTime + 0.15
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(scroll.scrollOffset.y, (offset + target) / 2, accuracy: 1e-8)
            now = plan.finish
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(scroll.scrollOffset.y, target)
            XCTAssertFalse(motion.glide.owned)
        }
    }

    func testDisplayLinkReleaseHandsTheRemainingPlanToTheContentClock() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        var drive = LoomTouchScrollConfiguration.ReleaseDrive.displayLink
        var now = 10.0
        var observed: [CGFloat] = []
        var handoffOffset: CGFloat?
        motion.glide.now = { now }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(releaseDrive: drive) }
        view.targetForScrollRelease = { _, _, _ in 350 }
        view.addScrollObserver { [weak view] element in
            guard let view, view.isDisplayLinkDrivenScrollRelease(in: element) else { return }
            let pixel = 1 / max(1, layer.contentsScale)
            XCTAssertEqual(-layer.content.position.y, element.scrollOffset.y, accuracy: pixel)
            XCTAssertNil(view.glidePath(of: element))
            observed.append(element.scrollOffset.y)
            if observed.count == 2 {
                handoffOffset = -layer.content.position.y
                drive = .layerKeyframes
            }
        }

        let plan = try XCTUnwrap(performRelease(host, scroll, offset: 60, velocity: 900))
        XCTAssertTrue(view.isDisplayLinkDrivenScrollRelease(in: scroll))
        XCTAssertNil(layer.content.animation(forKey: LoomView.glideAnimationKey))
        now = plan.frames.frame(8)
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(observed, [plan.offset(at: now)])
        XCTAssertNil(layer.glideTrack)
        now = plan.frames.frame(16)
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(observed.last, plan.offset(at: now))
        let continuation = try XCTUnwrap(motion.glide.plan)
        let track = try XCTUnwrap(layer.glideTrack)
        XCTAssertFalse(view.isDisplayLinkDrivenScrollRelease(in: scroll))
        XCTAssertEqual(track.times.first, layer.content.convertTime(now, from: nil))
        XCTAssertEqual(track.offsets.first, try XCTUnwrap(handoffOffset))
        XCTAssertEqual(continuation.speed(at: now), plan.speed(at: now))
        XCTAssertEqual(continuation.finish, plan.finish)
        XCTAssertEqual(continuation.rest, 350)
        now = continuation.finish
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, 350)
        XCTAssertFalse(motion.glide.owned)
    }

    func testRemovingAViewportInsetAndHandingOffOnTheSameSteppedFrame() throws {
        let host = try LoomHost(#"""
        state inset = 96
        state rows = range(0, 32)
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().fill("#2481cc").frame(height: 64).fillWidth().id("row-\(row)")
                }
            }
        }.frame(width: 300, height: 400).contentInsets(top: inset).id("list")
        """#, trust: .app)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let row = try XCTUnwrap(view.element(id: "row-0"))
        let rowLayer = try XCTUnwrap(row.renderObject as? CALayer)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        let pixel = 1 / max(1, layer.contentsScale)
        var drive = LoomTouchScrollConfiguration.ReleaseDrive.displayLink
        var insetPasses = 0
        var steppedOffset: CGFloat?
        var now = 10.0
        motion.glide.now = { now }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(releaseDrive: drive) }
        view.addScrollObserver { [weak view] element in
            guard let view, element === scroll, drive == .displayLink, view.isDisplayLinkDrivenScrollRelease(in: element),
                  element.scrollOffset.y - element.contentInsetTop > 4 else { return }
            guard let hold = view.scrollPosition(of: element) else {
                XCTFail("Expected the visible row's scroll anchor")
                return
            }
            XCTAssertEqual(hold.key.asInt, 0)
            let rowY = rowLayer.convert(rowLayer.bounds, to: view.content).minY
            let oldOffset = element.scrollOffset.y
            view.performAfterScrollUpdate { [weak view] in
                guard let view else { return }
                insetPasses += 1
                XCTAssertFalse(view.isApplyingScroll)
                XCTAssertNil(layer.glideTrack)
                view.setScrollPosition(hold, in: element, updateImmediately: false)
                view.runtime.set("inset", .int(0))
                view.updateNow()
                view.setScrollPosition(nil, in: element, updateImmediately: false)
                XCTAssertEqual(element.scrollOffset.y, oldOffset - 96, accuracy: 1e-8)
                XCTAssertEqual(rowLayer.convert(rowLayer.bounds, to: view.content).minY, rowY, accuracy: pixel)
                steppedOffset = -layer.content.position.y
            }
            drive = .layerKeyframes
        }

        let original = try XCTUnwrap(performRelease(host, scroll, offset: 60, velocity: 900))
        now = original.frames.frame(5)
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(insetPasses, 0)
        XCTAssertNil(layer.glideTrack)
        let shiftedBefore = motion.glide.shifted

        now = original.frames.frame(6) + original.frames.period / 3
        XCTAssertGreaterThan(original.offset(at: now) - 96, 4)
        XCTAssertTrue(motion.tickGlide())
        let continuation = try XCTUnwrap(motion.glide.plan)
        let track = try XCTUnwrap(layer.glideTrack)
        let handoffTime = layer.content.convertTime(now, from: nil)
        XCTAssertEqual(insetPasses, 1)
        XCTAssertEqual(scroll.contentInsetTop, 0)
        XCTAssertEqual(motion.glide.shifted - shiftedBefore, -96, accuracy: 1e-8)
        XCTAssertEqual(continuation.rest, original.rest - 96)
        XCTAssertEqual(continuation.finish, original.finish)
        XCTAssertEqual(continuation.speed(at: now), original.speed(at: now))
        XCTAssertEqual(track.times.first, handoffTime)
        XCTAssertEqual(track.offset(at: handoffTime), try XCTUnwrap(steppedOffset))
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
        XCTAssertEqual(animation.beginTime, handoffTime)
        XCTAssertEqual(try XCTUnwrap((animation.values as? [NSValue])?.first).cgPointValue.y, 0)
        XCTAssertFalse(view.isDisplayLinkDrivenScrollRelease(in: scroll))

        now = continuation.finish
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, original.rest - 96)
        XCTAssertFalse(motion.glide.owned)
    }

    func testScrollObserverCanApplyInsetBeforeTheTouchStepReturns() throws {
        let host = try LoomHost("""
        state inset = 0
        ScrollView {
            Rect().frame(width: 300, height: 1500)
        }.frame(width: 300, height: 400).contentInsets(top: inset).id("list")
        """)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        var applied = false
        view.addScrollObserver { [weak view] element in
            guard let view, !applied, element.scrollOffset.y < -1 else { return }
            XCTAssertTrue(view.isApplyingScroll)
            view.performAfterScrollUpdate { [weak view] in
                guard let view else { return }
                XCTAssertFalse(view.isApplyingScroll)
                XCTAssertFalse(view.isUpdating)
                applied = true
                view.runtime.set("inset", .int(96))
                view.updateNow()
            }
        }
        let pan = ScriptedPan()
        let point = CGPoint(x: 150, y: 200)
        pan.physicalOrigin = point
        pan.start = view.convert(point, to: nil)
        pan.travel.y = 30
        pan.state = .began
        view.panned(pan)
        XCTAssertTrue(applied)
        XCTAssertEqual(scroll.contentInsetTop, 96)
        pan.travel = .zero
        pan.state = .cancelled
        view.panned(pan)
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

    func testRecognizerRelativeDragExcludesRawTravelBeforeRecognition() throws {
        for preRecognition in [CGFloat(16), 96] {
            for optedIn in [false, true] {
                let host = try LoomHost(Self.document)
                let view = host.view
                let scroll = try XCTUnwrap(view.element(id: "list"))
                view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: optedIn) }
                view.scroll(scroll, toOffset: 100, animated: false)
                let origin = CGPoint(x: 150, y: 200)
                let pan = ScriptedPan()
                pan.physicalOrigin = origin
                pan.start = view.convert(CGPoint(x: origin.x, y: origin.y - preRecognition), to: nil)
                pan.state = .began
                pan.travel.y = -5
                view.panned(pan)
                let first = optedIn ? 105 : 95 + preRecognition
                XCTAssertEqual(scroll.scrollOffset.y, first)
                pan.state = .changed
                pan.start.y += pan.travel.y
                pan.travel.y = -20
                view.panned(pan)
                XCTAssertEqual(scroll.scrollOffset.y, first + 20)
                pan.state = .cancelled
                view.panned(pan)

                if optedIn {
                    view.scroll(scroll, toOffset: 100, animated: false)
                    let time = CACurrentMediaTime()
                    XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: CGPoint(x: 0, y: -5),
                                                        timestamp: time, velocity: .zero))
                    XCTAssertEqual(scroll.scrollOffset.y, first)
                    XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .changed, translation: CGPoint(x: 0, y: -25),
                                                        timestamp: time + 0.02, velocity: .zero))
                    XCTAssertEqual(scroll.scrollOffset.y, first + 20)
                }
            }
        }
    }

    func testDeferredRevealKeepsTranslationFromRecognizerBegin() throws {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 300, height: 80).fill(.card).id("row")
                    .reveal(style: "itemList", trailing: [["id": "pin", "title": "Pin"]]) { }
                Rect().frame(width: 300, height: 1200)
            }
        }.frame(width: 300, height: 400).id("list")
        """)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let row = try host.frame(of: "row")
        let origin = CGPoint(x: row.midX, y: row.midY)
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(usesRecognizerRelativeTranslation: true) }
        let pan = ScriptedPan()
        pan.physicalOrigin = origin
        pan.start = view.convert(CGPoint(x: origin.x, y: origin.y - 3), to: nil)
        pan.state = .began
        pan.travel.y = -3
        view.panned(pan)
        XCTAssertNotNil(view.pendingTouchRevealPan)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        pan.state = .changed
        pan.travel.y = -9
        view.panned(pan)
        XCTAssertNil(view.pendingTouchRevealPan)
        XCTAssertNil(view.revealSession)
        XCTAssertEqual(scroll.scrollOffset.y, 9)
        pan.start.y += pan.travel.y
        pan.travel.y = -10
        view.panned(pan)
        XCTAssertEqual(scroll.scrollOffset.y, 19)
    }

    func testMaximumRefreshRateForReleaseRetargetAndSteppedHandoff() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        let fixed = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        view.scrollRefreshRateOverride = 120
        XCTAssertNil(LoomFrameClock.fixedMaximumRate(60))
        XCTAssertNil(LoomFrameClock.fixedMaximumRate(61))
        XCTAssertEqual(LoomFrameClock.fixedMaximumRate(90), 90)
        var drive = LoomTouchScrollConfiguration.ReleaseDrive.layerKeyframes
        var optsIn = false
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(releaseDrive: drive, requestsMaximumRefreshRate: optsIn) }
        func issued() throws -> CAKeyframeAnimation {
            try XCTUnwrap(layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
        }
        _ = try XCTUnwrap(performRelease(host, scroll, offset: 150, velocity: 950))
        XCTAssertNotEqual(try issued().preferredFrameRateRange, fixed)
        XCTAssertEqual(try issued().calculationMode, .discrete)
        XCTAssertNil(view.frameClock?.maximumReleaseRate)
        motion.stopGlide(touching: true)
        optsIn = true
        let flight = try XCTUnwrap(performRelease(host, scroll, offset: scroll.maxScrollOffset - 120, velocity: 1500))
        XCTAssertEqual(flight.frames.period, 1 / 120, accuracy: 1e-9)
        let animation = try issued()
        XCTAssertEqual(animation.preferredFrameRateRange, fixed)
        XCTAssertEqual(animation.calculationMode, .linear)
        XCTAssertEqual(animation.values?.count, animation.keyTimes?.count)
        XCTAssertEqual(view.frameClock?.displayLinkFrameRateRange, fixed)
        let track = try XCTUnwrap(layer.glideTrack)
        let start = try XCTUnwrap(track.times.first)
        let next = try XCTUnwrap(track.times.dropFirst().first)
        XCTAssertEqual(next - start, 1 / 120, accuracy: 1e-8)
        XCTAssertNotEqual(track.offsets[0], track.offsets[1])
        XCTAssertEqual(track.offset(at: (start + next) / 2), (track.offsets[0] + track.offsets[1]) / 2, accuracy: 1e-6)
        let issues = view.glideIssues
        view.scrollBounces = false
        now += 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertGreaterThan(view.glideIssues, issues)
        XCTAssertEqual(try issued().preferredFrameRateRange, fixed)
        motion.stopGlide(touching: true)

        drive = .displayLink
        _ = try XCTUnwrap(performRelease(host, scroll, offset: 120, velocity: 950))
        XCTAssertNil(layer.content.animation(forKey: LoomView.glideAnimationKey))
        XCTAssertEqual(view.frameClock?.displayLinkFrameRateRange, fixed)
        drive = .layerKeyframes
        now += 0.02
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(try issued().preferredFrameRateRange, fixed)
        XCTAssertEqual(view.frameClock?.displayLinkFrameRateRange, fixed)
        motion.stopGlide(touching: true)
        XCTAssertNil(view.frameClock?.maximumReleaseRate)

        view.scroll(scroll, toOffset: 0, animated: false)
        layer.addResidual(y: 20, curve: LoomCurve(kind: .timing("linear"), duration: 10, delay: 0), offset: 0)
        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.state = .began
        view.panned(pan)
        let brakeKey = try XCTUnwrap(layer.content.animationKeys()?.first { $0.hasPrefix(ScrollLayer.residualPrefix) })
        XCTAssertEqual(layer.content.animation(forKey: brakeKey)?.preferredFrameRateRange, fixed)
    }

    func testOptedInGlideSamplesAt120WhenTheScreenReports60() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        view.scrollRefreshRateOverride = 60
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(requestsMaximumRefreshRate: true) }
        let now = CACurrentMediaTime()
        view.layerScrollMotion.glide.now = { now }
        XCTAssertNil(view.maximumMotionRefreshRateRange)
        CATransaction.begin()
        defer { CATransaction.commit() }
        let key = LoomView.glideAnimationKey
        let pin = CALayer()
        pin.zPosition = 1
        layer.content.addSublayer(pin)
        let flight = try XCTUnwrap(performRelease(host, scroll, offset: 100, velocity: 1100))
        let installed = try XCTUnwrap(layer.content.animation(forKey: key) as? CAKeyframeAnimation)
        let times = try XCTUnwrap(installed.keyTimes).map { $0.doubleValue * installed.duration }
        let values = try XCTUnwrap(installed.values as? [NSValue]).map { $0.cgPointValue.y }
        XCTAssertEqual(times.count, values.count)
        XCTAssertGreaterThan(try XCTUnwrap(times.last), 1)
        XCTAssertTrue(zip(times, times.dropFirst()).allSatisfy { $0.1 - $0.0 <= 1.0 / 120 + 1e-8 })
        XCTAssertEqual(flight.frames.period, 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(installed.calculationMode, .linear)
        let rendered = LoomGlideTrack(times: times, offsets: values, position: 0, interpolates: true)
        let positions = Set((0..<120).map { (rendered.offset(at: Double($0) / 120) * 3).rounded() })
        XCTAssertGreaterThanOrEqual(positions.count, 90)
        XCTAssertEqual(installed.preferredFrameRateRange, .default)
        XCTAssertNil(view.frameClock?.maximumReleaseRate)
        XCTAssertEqual(pin.animation(forKey: ScrollLayer.pinPrefix + key)?.preferredFrameRateRange, .default)
        XCTAssertEqual(pin.animation(forKey: LoomLayerScrolling.glidePinKey)?.preferredFrameRateRange, .default)

        let media = LoomMediaScrollContainer(frame: view.bounds)
        view.addSubview(media)
        layer.mirrorDocument = media.document
        media.place(frame: view.bounds, content: layer.content)
        let mirror = try XCTUnwrap(layer.mirror?.animation(forKey: key) as? CAKeyframeAnimation)
        XCTAssertEqual(mirror.preferredFrameRateRange, installed.preferredFrameRateRange)
        XCTAssertEqual(mirror.calculationMode, .linear)
        XCTAssertEqual(mirror.keyTimes, installed.keyTimes)
        XCTAssertEqual(mirror.values as? [NSValue], installed.values as? [NSValue])
        layer.mirrorDocument = nil
        XCTAssertNil(media.document.layer.animation(forKey: key))
        view.layerScrollMotion.stopGlide(touching: true)
    }

    func testMaximumRefreshRateIsOptInForPagerSettle() throws {
        let fixed = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        for optedIn in [false, true] {
            let host = try LoomHost("""
            state page = 0
            Pager(selection: $page) {
                Rect().fill(.card).frame(width: 300, height: 400)
                Rect().fill(.background).frame(width: 300, height: 400)
            }.frame(width: 300, height: 400).id("pages")
            """)
            let view = host.view
            let pager = try XCTUnwrap(view.element(id: "pages"))
            let layer = try XCTUnwrap(pager.renderObject as? ScrollLayer)
            view.scrollRefreshRateOverride = 120
            if optedIn { view.pagerRequestsMaximumRefreshRate = { $0 === pager } }
            let pan = ScriptedPan()
            pan.start = view.convert(CGPoint(x: 150, y: 100), to: nil)
            let direction: CGFloat = LoomNavigationView.isScrollInverted ? -1 : 1
            pan.state = .began
            pan.travel.x = direction * 18
            view.panned(pan)
            pan.state = .changed
            for distance in [CGFloat(66), 54] {
                pan.travel.x = direction * distance
                view.panned(pan)
            }
            XCTAssertGreaterThan(pager.scrollOffset.x, 0)
            pan.state = .ended
            pan.travel = .zero
            view.panned(pan)
            let settle = try XCTUnwrap(layer.content.animation(forKey: LoomView.revealKey))
            XCTAssertEqual(settle.preferredFrameRateRange == fixed, optedIn)
            XCTAssertEqual(view.frameClock?.displayLinkFrameRateRange == fixed, optedIn)
            XCTAssertEqual(layer.pagerFrameRateRequest != nil, optedIn)
            layer.cancelReveal()
            XCTAssertNil(layer.pagerFrameRateRequest)
            XCTAssertNotEqual(view.frameClock?.displayLinkFrameRateRange, fixed)
        }
    }

    func testOptedInPagerSettleRatesReachTheNativePageFollowers() throws {
        let host = try LoomHost("""
        state page = 0
        Pager(selection: $page) {
            Media("first").frame(width: 300, height: 400).id("first")
            Media("second").frame(width: 300, height: 400).id("second")
        }.frame(width: 300, height: 400).id("pager")
        """)
        let view = host.view
        view.hostedViewsFollowScroll = false
        view.media = { _, _ in PagerMedia() }
        let pager = try XCTUnwrap(view.element(id: "pager"))
        view.pagerRequestsMaximumRefreshRate = { $0 === pager }
        view.scrollRefreshRateOverride = 120
        let fixed = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        CATransaction.begin()
        defer { CATransaction.commit() }
        view.runtime.set("page", .int(1))
        view.updateNow()
        let layer = try XCTUnwrap(pager.renderObject as? ScrollLayer)
        let settle = try XCTUnwrap(layer.content.animation(forKey: LoomView.revealKey) as? CASpringAnimation)
        XCTAssertEqual(settle.preferredFrameRateRange, fixed)
        XCTAssertEqual(view.frameClock?.displayLinkFrameRateRange, fixed)
        for id in ["first", "second"] {
            let element = try XCTUnwrap(view.element(id: id))
            let native = try XCTUnwrap(view.nativeView(for: element))
            let key = try XCTUnwrap(native.layer.animationKeys()?.first { $0.hasPrefix(LoomNativeFollow.keyPrefix) })
            let mirror = try XCTUnwrap(native.layer.animation(forKey: key) as? CASpringAnimation)
            XCTAssertEqual(mirror.preferredFrameRateRange, fixed)
            XCTAssertEqual(mirror.speed, settle.speed)
        }
    }

    private final class PagerMedia: LoomNativeControl {
        let view = UIView()
        var followsAncestorMotion: Bool { true }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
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
