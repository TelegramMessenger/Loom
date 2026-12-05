import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class DeclaredEdgesTests: XCTestCase {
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
