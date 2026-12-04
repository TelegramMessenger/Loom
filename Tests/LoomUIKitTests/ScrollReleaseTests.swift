#if os(iOS)
import LoomCore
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
        XCTAssertEqual(declined.momentum.initialVelocity, original.momentum.initialVelocity)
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
        XCTAssertEqual(plan.momentum.velocity(at: 0), 900, accuracy: 0.000001)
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
