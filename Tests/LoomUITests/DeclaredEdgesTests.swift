import AppKit
import LoomCompiler
import XCTest
@testable import LoomCore
@testable import LoomUI

final class DeclaredEdgesTests: XCTestCase {
    func testCommittedLazyRowKeysResolveHostFunctionsWithoutRealizingRows() throws {
        let source = """
        import identifiers
        state entries = [3, 1, 2]
        List {
            for item in entries key identifiers.key(item) {
                Text("\\(item)")
            }
        }
        """
        let libraries = LoomLibraries([LoomLibrary(name: "identifiers", summary: "", functions: [
            LoomFunction("key", ["item"], access: .app, summary: ""),
        ])])
        libraries.implement("identifiers.key") { .string("row-\($0[0].text)") }
        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let oldKeys: [Value] = [.string("row-3"), .string("row-1"), .string("row-2")]
        XCTAssertEqual(runtime.committedLazyRowKeys(of: list), oldKeys)
        XCTAssertTrue(list.children.isEmpty)
        let row = try XCTUnwrap(runtime.realize(list, row: 1))
        XCTAssertEqual(row.key, oldKeys[1])
        XCTAssertNil(runtime.committedLazyRowKeys(of: row))
        runtime.set("entries", .list([.int(2), .int(4)]))
        XCTAssertEqual(runtime.committedLazyRowKeys(of: list), oldKeys)
        _ = runtime.flush()
        XCTAssertEqual(runtime.committedLazyRowKeys(of: list), [.string("row-2"), .string("row-4")])
    }

    func testBothDeclaredByDefault() throws {
        let fixture = try AnchoredListFixture()
        let edges = fixture.view.declaredEdges(of: fixture.scroll)
        XCTAssertTrue(edges.top && edges.bottom)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, fixture.scroll.maxScrollOffset)
    }

    func testUndeclaredBottomNeverSticks() throws {
        let fixture = try AnchoredListFixture()
        fixture.view.setDeclaredEdges(top: true, bottom: false, in: fixture.scroll)
        fixture.apply(.edge(.bottom))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, fixture.scroll.maxScrollOffset)
        XCTAssertFalse(fixture.scroll.sticksToBottom)
        fixture.scroll.sticksToBottom = true
        XCTAssertFalse(fixture.scroll.sticksToBottom)
    }

    func testRowAnchorMayRestPastUndeclaredEdge() throws {
        let fixture = try AnchoredListFixture()
        fixture.view.setDeclaredEdges(top: false, bottom: false, in: fixture.scroll)
        fixture.apply(.row(key: .int(0), offsetFromInsetEdge: 25, edge: .top))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, -25, accuracy: 0.5)
        fixture.apply(.row(key: .int(99), offsetFromInsetEdge: 40, edge: .bottom))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, fixture.scroll.maxScrollOffset + 40, accuracy: 0.5)
    }

    func testRedeclaringClampsAtNextLayout() throws {
        let fixture = try AnchoredListFixture()
        fixture.view.setDeclaredEdges(top: false, bottom: true, in: fixture.scroll)
        fixture.apply(.row(key: .int(0), offsetFromInsetEdge: 90, edge: .top))
        fixture.view.setDeclaredEdges(top: true, bottom: true, in: fixture.scroll)
        fixture.view.updateNow()
        XCTAssertEqual(fixture.scroll.scrollOffset.y, 0)
    }

    func testOpenEdgeFlightContinuesWithoutBand() throws {
        let frames = LoomGlideFrames(phase: 0, period: 1.0 / 120)
        let flight = LoomTouchFlight(at: 0, from: 190, velocity: 2, rate: 0.998, vScale: 1,
                                     maxY: 200, bounceTop: true, bounceBottom: false, frames: frames, maxOpen: true)
        XCTAssertGreaterThan(flight.last.offset, 200)
        XCTAssertNil(flight.bounceTime)
        XCTAssertNotNil(flight.translatedRemaining(by: 80, at: 0.1, maxY: 200, maxOpen: true))
    }

    func testReleaseRelativeEdgeArrivalAndRest() throws {
        let time = 10.0
        let period = 1.0 / 120
        let frames = LoomGlideFrames(phase: time, period: period, interpolates: true, releaseRelative: true)
        let plan = LoomGlidePlan(at: time, from: 156, touchVelocity: -2, rate: 0.998, vScale: 1,
                                 maxY: 1_000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 3, frames: frames)
        let points = plan.samples(from: time)
        let arrival = try XCTUnwrap(plan.edgeArrival(publishedAt: time, from: 156, bakedTimes: points.times, bakedOffsets: points.offsets))
        XCTAssertEqual(arrival.time, 11.0 / 120, accuracy: 0.00005)
        XCTAssertEqual(arrival.velocity, -1555.4, accuracy: 0.05)
        XCTAssertEqual(plan.rest, 0, accuracy: 0.5)
        XCTAssertEqual(plan.finish - time, 0.8, accuracy: period)
    }

    func testReleaseRelativeOpeningInterpolatesFromLift() throws {
        let time = 10.0
        let period = 1.0 / 120
        let linear = LoomGlideFrames(phase: time, period: period, interpolates: true, releaseRelative: true)
        let discrete = LoomGlideFrames(phase: time, period: period)
        func plan(_ frames: LoomGlideFrames) -> LoomGlidePlan {
            LoomGlidePlan(at: time, from: 2_024, touchVelocity: 5, rate: 0.998, vScale: 1,
                          maxY: 10_000, clipHeight: 400, bounceTop: true, bounceBottom: true, scale: 3, frames: frames)
        }
        let aligned = plan(linear)
        let baseline = plan(discrete)
        XCTAssertEqual(aligned.offset(at: time), 2_024)
        XCTAssertEqual(aligned.offset(at: time + 0.0013), 2_030.448, accuracy: 0.5)
        XCTAssertEqual(aligned.rest, 4_514, accuracy: 0.5)
        XCTAssertEqual(aligned.finish - time, 373 * period, accuracy: period)
        XCTAssertEqual(baseline.samples(from: time).times[1] - time, period / 2, accuracy: 1e-9)
        XCTAssertEqual(baseline.rest, 4_514.051164, accuracy: 1e-6)
    }

    func testOpenEdgeTrackpadGestureCrossesWithoutStretch() throws {
        for top in [true, false] {
            let fixture = try AnchoredListFixture(bottom: false)
            let (view, scroll) = (fixture.view, fixture.scroll)
            let motion = view.layerScrollMotion
            let edge = top ? 0 : scroll.maxScrollOffset
            fixture.move(to: edge)
            view.setDeclaredEdges(top: !top, bottom: top, in: scroll)
            let delta: Double = top ? 46 : -46
            let sample = ScrollGestureVelocityModel.Event(acceleratedDeltaX: 0, acceleratedDeltaY: delta,
                                                          unacceleratedDeltaX: 0, unacceleratedDeltaY: delta,
                                                          timestamp: 100, phase: .began)
            XCTAssertFalse(motion.bounces(scroll, top: top))
            motion.beginTrackpad(scroll, sample)
            motion.synchronizeTrackpad(scroll, at: 100)
            XCTAssertEqual(scroll.scrollOffset.y, edge - delta, accuracy: 0.5)
            XCTAssertEqual(view.overscroll(of: scroll), 0)
            XCTAssertFalse(motion.trackpad?.isStretched ?? true)
        }
    }

    func testWheelStepsPastOpenBottom() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        let edge = scroll.maxScrollOffset
        view.setDeclaredEdges(top: true, bottom: false, in: scroll)
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        view.scrollWheel(with: event, scrolling: scroll)
        view.layerScrollMotion.flush()
        XCTAssertEqual(scroll.scrollOffset.y, edge + 24, accuracy: 0.5)
        XCTAssertEqual(view.overscroll(of: scroll), 0)
    }

    func testRedeclaringBottomRetargetsAnActiveGlide() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let motion = fixture.view.layerScrollMotion
        let maximum = fixture.scroll.maxScrollOffset
        var time = CACurrentMediaTime()
        motion.glide.now = { time }
        defer {
            motion.stopGlide(touching: false)
            motion.glide.now = nil
        }
        fixture.view.scrollElasticity = .none
        fixture.move(to: maximum - 80)
        fixture.view.setDeclaredEdges(top: true, bottom: false, in: fixture.scroll)
        fixture.view.updateNow()
        XCTAssertTrue(motion.startPhysicsGlide(fixture.scroll, velocity: 1_500))
        XCTAssertGreaterThan(try XCTUnwrap(motion.glide.plan).rest, maximum)

        time += 0.025
        XCTAssertTrue(motion.tickGlide())
        let previous = fixture.scroll.scrollOffset.y
        fixture.view.setDeclaredEdges(top: true, bottom: true, in: fixture.scroll)
        fixture.view.updateNow()
        XCTAssertTrue(motion.tickGlide())
        let plan = try XCTUnwrap(motion.glide.plan)
        XCTAssertFalse(plan.maxOpen)
        XCTAssertEqual(plan.rest, maximum, accuracy: 0.5)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, previous, accuracy: 0.5)

        time = plan.finish + 0.01
        _ = motion.tickGlide()
        XCTAssertEqual(fixture.scroll.scrollOffset.y, maximum, accuracy: 0.5)
        XCTAssertFalse(motion.glide.owned)
    }
}
