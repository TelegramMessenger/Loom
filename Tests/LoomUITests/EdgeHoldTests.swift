import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class EdgeHoldTests: XCTestCase {
    func testHoldWithoutMovingContentKeepsPresented() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        view.layerScrollMotion.place(scroll, scroll.maxScrollOffset + 45)
        let model = scroll.scrollOffset
        let shown = view.visualScrollOffset(of: scroll)
        view.holdEdge(.bottom, displacement: 45, movesContent: false, in: scroll)
        XCTAssertEqual(scroll.scrollOffset, model)
        XCTAssertEqual(view.visualScrollOffset(of: scroll), shown)
        XCTAssertEqual(view.overscroll(of: scroll), 0)
    }

    func testHoldMovingContentCarriesOffset() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        let maximum = scroll.maxScrollOffset
        view.holdEdge(.bottom, displacement: 60, movesContent: true, in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, maximum + 60, accuracy: 0.5)
        XCTAssertEqual(view.visualScrollOffset(of: scroll).y, maximum + 60, accuracy: 0.5)
        view.holdEdge(.bottom, displacement: 0, movesContent: true, in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, maximum, accuracy: 0.5)
    }

    func testShrinkingRestingHoldStartsSpringBackGlide() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        let motion = view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        defer { motion.stopGlide(touching: true) }
        let maximum = scroll.maxScrollOffset
        view.holdEdge(.bottom, displacement: 60, movesContent: true, in: scroll)
        XCTAssertFalse(motion.glide.owned)

        view.holdEdge(.bottom, displacement: 0, movesContent: false, in: scroll)
        let plan = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(view.visualScrollOffset(of: scroll).y, maximum + 60, accuracy: 0.5)
        XCTAssertEqual(plan.rest, maximum, accuracy: 0.5)
        now = plan.finish + 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, maximum, accuracy: 0.5)
    }

    func testHoldRebasesSpringBackGlide() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        let motion = view.layerScrollMotion
        var now = CACurrentMediaTime()
        motion.glide.now = { now }
        defer { motion.stopGlide(touching: true) }
        let maximum = scroll.maxScrollOffset
        motion.place(scroll, maximum + 70)
        XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 0))
        now += 0.025
        XCTAssertTrue(motion.tickGlide())
        let shown = view.visualScrollOffset(of: scroll).y
        view.holdEdge(.bottom, displacement: 25, movesContent: false, in: scroll)
        let updated = try XCTUnwrap(motion.glide.plan)
        XCTAssertEqual(updated.rest, maximum + 25, accuracy: 0.5)
        XCTAssertEqual(view.visualScrollOffset(of: scroll).y, shown, accuracy: 0.5)
        now = updated.finish + 0.01
        XCTAssertTrue(motion.tickGlide())
        XCTAssertEqual(scroll.scrollOffset.y, maximum + 25, accuracy: 0.5)
    }

    func testInsetsUnchangedWhileHeld() throws {
        let fixture = try AnchoredListFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        view.applyAnchored(in: scroll, anchor: .edge(.bottom), insets: .init(top: 12, bottom: 25)) {}
        let originalSize = scroll.contentSize
        view.holdEdge(.bottom, displacement: 48, movesContent: true, in: scroll)
        XCTAssertEqual(scroll.contentInsetTop, 12)
        XCTAssertEqual(scroll.contentInsetBottom, 25)
        XCTAssertEqual(scroll.contentSize, originalSize)
        XCTAssertEqual(view.edgeDisplacement(of: scroll, at: .bottom), 48)
        XCTAssertEqual(view.edgeDisplacement(of: scroll, at: .top), 0)
    }
}
