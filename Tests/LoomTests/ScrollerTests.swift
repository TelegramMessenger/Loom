@testable import LoomCore
import XCTest

final class ScrollerTests: XCTestCase {
    private let scroller = LoomScroller(start: 10, track: 200, visible: 300, content: 1200)

    private func press(_ point: CGFloat, jumps: Bool) -> LoomScrollerPress {
        LoomScrollerPress(at: point, knob: 85, length: 50, jumps: jumps, page: 276)
    }

    func testTheKnobTakesTheVisibleShareOfTheTrack() {
        XCTAssertEqual(scroller.length(at: 0), 50)
        XCTAssertEqual(scroller.length(at: 900), 50)
        XCTAssertEqual(LoomScroller(start: 0, track: 200, visible: 200, content: 100_000).length(at: 0), 24)
        XCTAssertEqual(LoomScroller(start: 0, track: 6, visible: 200, content: 1000).length(at: 0), 6)
    }

    func testTheKnobShrinksWhileTheContentIsPastAnEnd() {
        XCTAssertEqual(scroller.length(at: -10), 40)
        XCTAssertEqual(scroller.length(at: 915), 35)
        XCTAssertEqual(scroller.length(at: -500), 8)
        XCTAssertEqual(LoomScroller(start: 0, track: 6, visible: 200, content: 1000).length(at: -500), 6)
    }

    func testTheKnobStaysInTheTrack() {
        XCTAssertEqual(scroller.position(at: -30, length: 50), 10)
        XCTAssertEqual(scroller.position(at: 450, length: 50), 85)
        XCTAssertEqual(scroller.position(at: 2000, length: 50), 160)
    }

    func testADragKeepsTheGrabbedPointUnderThePointer() {
        XCTAssertEqual(scroller.offset(dragging: 110, grab: 0.5, length: 50), 450)
        XCTAssertEqual(scroller.offset(dragging: 0, grab: 0.5, length: 50), 0)
        XCTAssertEqual(scroller.offset(dragging: 500, grab: 0.5, length: 50), 900)
        XCTAssertEqual(LoomScroller(start: 0, track: 24.5, visible: 30, content: 90).offset(dragging: 0.5, grab: 0, length: 24), 30)
    }

    func testAPressHoldsTheKnobJumpsOrPages() {
        XCTAssertEqual(press(85, jumps: false), .holds(grab: 0, moves: false))
        XCTAssertEqual(press(95, jumps: true), .holds(grab: 0.2, moves: false))
        XCTAssertEqual(press(135, jumps: false), .holds(grab: 1, moves: false))
        XCTAssertEqual(press(40, jumps: true), .holds(grab: 0.5, moves: true))
        XCTAssertEqual(press(40, jumps: false), .pages(-276))
        XCTAssertEqual(press(136, jumps: false), .pages(276))
    }

    func testTheBarIsNeededForMoreThanAPointOfOverflow() {
        XCTAssertFalse(LoomScroller(start: 0, track: 200, visible: 200, content: 201).isNeeded)
        XCTAssertTrue(LoomScroller(start: 0, track: 200, visible: 200, content: 202).isNeeded)
    }

    func testTheSizesOfTheBar() {
        XCTAssertEqual([LoomScroller.reach, LoomScroller.width, LoomScroller.hoverWidth, LoomScroller.inset], [12, 3, 7, 2])
    }

    func testTheBarStaysASecondAndThenFades() {
        XCTAssertEqual(LoomScroller.strength(after: 0), 1)
        XCTAssertEqual(LoomScroller.strength(after: 1), 1)
        XCTAssertEqual(LoomScroller.strength(after: 1.15), 0.5, accuracy: 0.001)
        XCTAssertEqual(LoomScroller.strength(after: 2), 0)
    }

    func testTrackHitZoneRespectsInsetsAndWideSkinnedKnob() throws {
        let style = LoomScrollIndicator.Style(width: 14, radius: 2, inset: 4, day: nil, night: nil, hoverWidth: 16)
        let track = try XCTUnwrap(LoomScrollTrack(width: 200, height: 200, contentHeight: 1000, scrollerInsets: (12, 16), chromeInsets: (0, 0), style: style))
        XCTAssertEqual([CGPoint(x: 195, y: 11), CGPoint(x: 195, y: 12), CGPoint(x: 195, y: 184), CGPoint(x: 180, y: 50), CGPoint(x: 179, y: 50)].map { track.contains($0) }, [false, true, false, true, false])
        XCTAssertEqual(track.rect(at: 0, expanded: false, scale: 2).minX, 182)
        XCTAssertEqual(track.offset(at: 184, grab: 1), 800, accuracy: 0.01)
    }
}
