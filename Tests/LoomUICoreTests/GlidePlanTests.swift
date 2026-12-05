import Foundation
import XCTest
@testable import LoomUICore

final class GlidePlanTests: XCTestCase {
    private func reference(from origin: CGFloat, velocity: CGFloat, maxY: CGFloat, clip: CGFloat = 400, scale: CGFloat = 2) -> LoomScrollMomentum {
        LoomScrollMomentum(initialOrigin: Double(origin), velocity: Double(velocity), documentHeight: Double(maxY + clip), clipHeight: Double(clip), constrainedMinOrigin: 0, tolerance: Double(1 / scale))
    }

    func testThePlanIsTheCatesMomentumInScrollSpace() {
        let cases: [(x0: CGFloat, v: CGFloat, maxY: CGFloat)] = [
            (1000, 3000, 20000), (1000, -3000, 20000), (9500, 4000, 10000), (2000, 2500, 100000),
            (-80, 0, 5000), (5080, 1500, 5000), (300, -400, 5000), (0, -2000, 5000), (-21, -600, 1600), (1609, 0, 1600),
        ]
        for c in cases {
            let plan = LoomGlidePlan(at: 10, from: c.x0, velocity: c.v, maxY: c.maxY, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
            let model = reference(from: c.x0, velocity: c.v, maxY: c.maxY)
            let label = "x0=\(c.x0) v=\(c.v)"
            XCTAssertEqual(plan.finish, 10 + model.durationUntilStop, accuracy: 1e-12, label)
            XCTAssertEqual(Double(plan.rest), model.destinationOrigin, accuracy: 1e-9, label)
            for i in 0...Int(model.durationUntilStop * 1000) + 5 {
                let t = Double(i) / 1000
                XCTAssertEqual(Double(plan.offset(at: 10 + t)), model.position(at: t), accuracy: 1e-9, "\(label) t=\(t)")
            }
        }
    }

    func testTranslatingThePlanByWholePointsKeepsItsStartTimeAndDestination() {
        let plan = LoomGlidePlan(at: 10, from: 1000.25, velocity: 2800, maxY: 20000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        let moved = plan.translated(by: 37, maxY: 20037)
        XCTAssertEqual(moved.anchorTime, plan.anchorTime)
        XCTAssertEqual(moved.finish, plan.finish, accuracy: 1e-12)
        XCTAssertEqual(moved.rest, plan.rest + 37)
        for t in stride(from: 10.0, through: plan.finish, by: 0.0173) {
            XCTAssertEqual(moved.offset(at: t), plan.offset(at: t) + 37)
        }
    }

    func testTranslatingThePlanResynchronizesTheMomentumLikeAppKit() {
        let cases: [(x0: CGFloat, v: CGFloat, maxY: CGFloat, moved: CGFloat, newMaxY: CGFloat)] = [
            (1000.25, 2800, 20000, 37.4, 20037.4), (1000, 2800, 20000, 0, 1600), (9000, 4000, 9500, 120.5, 9620.5),
            (2000, -3000, 20000, -44.5, 20000), (500, 40000, 200000, 12.25, 200012.25), (300, -900, 5000, 0, 9000),
        ]
        for c in cases {
            let plan = LoomGlidePlan(at: 10, from: c.x0, velocity: c.v, maxY: c.maxY, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
            let moved = plan.translated(by: c.moved, maxY: c.newMaxY)
            let resynchronized = LoomScrollMomentum(
                initialOrigin: plan.momentum.initialOrigin + Double(c.moved),
                velocity: plan.momentum.initialVelocity,
                documentHeight: Double(c.newMaxY) + 400,
                clipHeight: 400,
                constrainedMinOrigin: 0,
                tolerance: 0.5,
                decelerationRate: plan.momentum.decelerationRate
            )
            let label = "x0=\(c.x0) v=\(c.v) moved=\(c.moved) maxY=\(c.newMaxY)"
            XCTAssertEqual(moved.anchorTime, plan.anchorTime, label)
            XCTAssertEqual(moved.finish, 10 + resynchronized.durationUntilStop, accuracy: 1e-12, label)
            XCTAssertEqual(Double(moved.rest), resynchronized.destinationOrigin, label)
            for i in 0...Int(resynchronized.durationUntilStop * 1000) + 5 {
                let t = Double(i) / 1000
                XCTAssertEqual(Double(moved.offset(at: 10 + t)), resynchronized.position(at: t), "\(label) t=\(t)")
            }
        }
    }

    func testAStretchedReleaseTowardTheFarEdgeTeleportsAsAppKitDoes() {
        let plan = LoomGlidePlan(at: 3, from: -10, velocity: 900, maxY: 100, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        XCTAssertGreaterThan(plan.finish, 3, "the release is not dropped")
        XCTAssertEqual(plan.rest, 100)
        XCTAssertEqual(plan.offset(at: 3), 90, "AppKit's elastic term uses the near edge's stretch with the far edge's bound and jumps from -10 to 90 at t = 0")
        XCTAssertEqual(plan.samples(from: 3).offsets.first, 90)
    }

    func testAStiffEdgeStopsTheGlideWhereItArrives() {
        let plan = LoomGlidePlan(at: 0, from: 1500, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: false, scale: 2)
        XCTAssertEqual(plan.rest, 1600)
        XCTAssertNil(plan.bounceTime)
        XCTAssertLessThan(plan.finish, LoomScrollMomentum(initialOrigin: 1500, velocity: 3000, documentHeight: 1e9, clipHeight: 400, constrainedMinOrigin: 0).durationUntilStop)
        for t in stride(from: 0.0, through: plan.finish + 0.5, by: 0.01) {
            XCTAssertLessThanOrEqual(plan.offset(at: t), 1600)
        }
        XCTAssertEqual(plan.offset(at: plan.finish), 1600)
        XCTAssertEqual(plan.offset(at: plan.finish - 0.0001), 1600, accuracy: 1)
        let atTheEdge = LoomGlidePlan(at: 0, from: 1600, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: false, scale: 2)
        XCTAssertEqual(atTheEdge.finish, 0)
    }

    func testTheRenderServerShowsWholePointsAndTheExactDestination() {
        let plan = LoomGlidePlan(at: 0, from: 800, velocity: 2000, maxY: 100000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2)
        let track = plan.samples(from: 0)
        XCTAssertEqual(track.times.count, track.offsets.count)
        XCTAssertEqual(track.times.first, 0)
        XCTAssertEqual(track.times.last, plan.finish)
        XCTAssertEqual(track.offsets.last, plan.rest)
        XCTAssertTrue(track.offsets.allSatisfy { $0 == $0.rounded() }, "every keyframe is a whole point")
        XCTAssertTrue(zip(track.offsets.dropLast(), track.offsets.dropFirst().dropLast()).allSatisfy { $0 < $1 }, "a keyframe exists only where the shown point changes")
        XCTAssertLessThanOrEqual(track.times.count, Int(plan.finish * 120) + 2, "at most one keyframe per display frame")
        let lazy = plan.samples(from: 0.1, until: 0.35)
        XCTAssertEqual(lazy.times.first, 0.1)
        XCTAssertEqual(lazy.times.last, 0.35)
        XCTAssertEqual(lazy.offsets.last, plan.offset(at: 0.35))
    }

    private func shown(_ track: (times: [TimeInterval], offsets: [CGFloat]), at t: TimeInterval) -> CGFloat {
        LoomGlideTrack(times: track.times, offsets: track.offsets, position: 0).offset(at: t)
    }

    func testEveryDisplayFrameShowsThePositionAppKitComputesForIt() {
        for rate in [60.0, 120.0] {
            for v: CGFloat in [400, 3000, 12000, 40000, -3000] {
                let frames = LoomGlideFrames(phase: 5.0031, period: 1 / rate)
                let plan = LoomGlidePlan(at: 5, from: 100000, velocity: v, maxY: 400000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2, frames: frames)
                let track = plan.samples(from: 5)
                XCTAssertLessThanOrEqual(track.times.count, Int((plan.finish - 5) * rate) + 3, "rate=\(rate) v=\(v)")
                var k = 0.0
                while frames.frame(k) < plan.finish + 0.1 {
                    let t = frames.frame(k)
                    for jitter in [-0.45, 0, 0.45] {
                        XCTAssertEqual(shown(track, at: t + jitter / rate), plan.offset(at: t), "rate=\(rate) v=\(v) frame \(k) jitter \(jitter)")
                    }
                    k += 1
                }
            }
        }
    }

    func testABounceIsSampledAtTheDisplayFramesToo() {
        let frames = LoomGlideFrames(phase: 0, period: 1.0 / 60)
        let plan = LoomGlidePlan(at: 0, from: 1500, velocity: 3000, maxY: 1600, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 2, frames: frames)
        XCTAssertNotNil(plan.bounceTime)
        let track = plan.samples(from: 0)
        for k in 0...Int(plan.finish * 60) + 6 {
            let t = Double(k) / 60
            XCTAssertEqual(shown(track, at: t), plan.offset(at: t), "frame \(k)")
        }
        XCTAssertEqual(shown(track, at: plan.finish + 1), 1600)
    }
}
