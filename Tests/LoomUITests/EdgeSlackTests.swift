import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class EdgeSlackTests: XCTestCase {
    func testRowRestsBeyondEdgeWithSlack() throws {
        let fixture = try AnchoredListFixture()
        let maximum = fixture.scroll.maxScrollOffset
        fixture.view.setEdgeSlack(top: .init(persistent: 30), bottom: .init(persistent: 60), in: fixture.scroll)
        fixture.apply(.row(key: .int(99), offsetFromInsetEdge: 45, edge: .bottom))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, maximum + 45, accuracy: 0.5)
        XCTAssertEqual(fixture.view.overscroll(of: fixture.scroll), 0)
        fixture.apply(.row(key: .int(0), offsetFromInsetEdge: 50, edge: .top))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, -30, accuracy: 0.5)
        XCTAssertEqual(fixture.scroll.maxScrollOffset, maximum)
    }

    func testBandAppliesAtExtendedEdge() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let scroll = fixture.scroll
        let motion = fixture.view.layerScrollMotion
        fixture.view.setEdgeSlack(top: .init(persistent: 60), bottom: .init(), in: scroll)
        let geometry = motion.trackpadGeometry(scroll)
        XCTAssertEqual(geometry.expandedTop, -60)
        XCTAssertEqual(geometry.stretch(atScrollPosition: -60), 0)
        XCTAssertEqual(geometry.stretch(atScrollPosition: -75), -15)
        motion.place(scroll, -75)
        XCTAssertEqual(fixture.view.overscroll(of: scroll), -15)
    }

    func testRetiringSlackShrinksOnlyToOffsetNeed() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let scroll = fixture.scroll
        fixture.view.setEdgeSlack(top: .init(persistent: 10, retiring: 80), bottom: .init(retiring: 50), in: scroll)
        scroll.scrollOffset.y = -35
        scroll.invalidateLayout()
        fixture.view.layoutEngine.layout(fixture.view.runtime.root, in: fixture.view.bounds.size)
        XCTAssertEqual(fixture.view.edgeSlack(of: scroll).top, .init(persistent: 10, retiring: 25))
        XCTAssertEqual(fixture.view.edgeSlack(of: scroll).bottom, .init())
        fixture.view.layerScrollMotion.move(scroll, to: -15)
        XCTAssertEqual(fixture.view.edgeSlack(of: scroll).top, .init(persistent: 10, retiring: 5))
        fixture.view.layerScrollMotion.move(scroll, to: -20)
        XCTAssertEqual(fixture.view.edgeSlack(of: scroll).top, .init(persistent: 10, retiring: 5))
    }

    func testRetiringSlackUntouchedOnGlideTicks() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let motion = fixture.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        defer { motion.stopGlide(touching: true) }
        fixture.view.setEdgeSlack(top: .init(retiring: 80), bottom: .init(), in: fixture.scroll)
        XCTAssertTrue(motion.startPhysicsGlide(fixture.scroll, velocity: 700))
        for _ in 0..<4 {
            now += 1.0 / 120
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(fixture.view.edgeSlack(of: fixture.scroll).top.retiring, 80)
        }
    }

    func testRetiresOnceAtGlideEnd() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let motion = fixture.view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        fixture.view.setEdgeSlack(top: .init(retiring: 80), bottom: .init(), in: fixture.scroll)
        XCTAssertTrue(motion.startPhysicsGlide(fixture.scroll, velocity: 700))
        now = try XCTUnwrap(motion.glide.plan).finish + 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertFalse(motion.glide.owned)
        XCTAssertEqual(fixture.view.edgeSlack(of: fixture.scroll).top.retiring, 0)
        XCTAssertFalse(motion.tickGlide())
    }

    func testIndependentLayoutCanRetireSlackDuringGlide() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let (view, scroll) = (fixture.view, fixture.scroll)
        let motion = view.layerScrollMotion
        motion.glide.now = { 100 }
        defer { motion.stopGlide(touching: true) }
        view.setEdgeSlack(top: .init(retiring: 60), bottom: .init(), in: scroll)
        XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 700))
        XCTAssertEqual(view.edgeSlack(of: scroll).top.retiring, 60)
        scroll.invalidateLayout()
        view.layoutEngine.layout(view.runtime.root, in: view.bounds.size)
        XCTAssertEqual(view.edgeSlack(of: scroll).top.retiring, 0)
        XCTAssertTrue(motion.glide.owned)
    }

    func testZeroSlackUnchanged() throws {
        let baseline = try AnchoredListFixture()
        let explicit = try AnchoredListFixture()
        explicit.view.setEdgeSlack(top: .init(), bottom: .init(), in: explicit.scroll)
        explicit.view.holdEdge(.bottom, displacement: 0, movesContent: true, in: explicit.scroll)
        for fixture in [baseline, explicit] {
            fixture.apply(.row(key: .int(99), offsetFromInsetEdge: 40, edge: .bottom))
            fixture.view.layerScrollMotion.glide.now = { 10 }
            XCTAssertTrue(fixture.view.layerScrollMotion.startPhysicsGlide(fixture.scroll, velocity: 850))
        }
        func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
        let before = layers(baseline.view.renderer.root)
        let after = layers(explicit.view.renderer.root)
        XCTAssertEqual(before.map(\.frame), after.map(\.frame))
        XCTAssertEqual(before.map(\.opacity), after.map(\.opacity))
        XCTAssertEqual(before.map { ($0.animationKeys() ?? []).sorted() }, after.map { ($0.animationKeys() ?? []).sorted() })
        let expected = try XCTUnwrap(baseline.view.glidePlan(of: baseline.scroll))
        let actual = try XCTUnwrap(explicit.view.glidePlan(of: explicit.scroll))
        XCTAssertEqual(expected.times, actual.times)
        XCTAssertEqual(expected.offsets, actual.offsets)
        XCTAssertFalse(explicit.scroll.hasEdgeExtensions)
    }
}
