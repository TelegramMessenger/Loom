#if os(iOS)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

@MainActor
struct EdgeScrollTouchFixture {
    let host: LoomHost
    let scroll: Element
    var view: LoomView { host.view }
    var motion: LoomLayerScrollMotion { view.layerScrollMotion }

    init(configuration: LoomTouchScrollConfiguration = .init(), contentHeight: Int = 1600) throws {
        host = try LoomHost("""
        ScrollView {
            Rect().frame(width: 300, height: \(contentHeight)).fill("#336699")
        }.frame(width: 300, height: 400).id("scroll")
        """)
        scroll = try XCTUnwrap(host.view.element(id: "scroll"))
        host.view.touchScrollConfiguration = { _ in configuration }
    }

    @discardableResult
    func pan(_ phase: LoomInputEvent.Phase, at time: CFTimeInterval, translation: CGFloat = 0,
             velocity: CGFloat = 0, indirect: Bool = false) -> Bool {
        view.replayTouchScroll(in: scroll, phase: phase, translation: CGPoint(x: 0, y: translation), timestamp: time,
                               velocity: CGPoint(x: 0, y: velocity), indirect: indirect)
    }
}

final class EdgeHoldTouchTests: XCTestCase {
    @MainActor
    func testHoldDuringDragNoJump() throws {
        let fixture = try EdgeScrollTouchFixture()
        let (view, scroll) = (fixture.view, fixture.scroll)
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: false)
        XCTAssertTrue(fixture.pan(.began, at: 100))
        XCTAssertTrue(fixture.pan(.changed, at: 100.01, translation: -100))
        let offset = scroll.scrollOffset.y
        XCTAssertGreaterThan(offset, scroll.maxScrollOffset)
        view.holdEdge(.bottom, displacement: 80, movesContent: false, in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, offset)
        XCTAssertTrue(fixture.pan(.changed, at: 100.02, translation: -100))
        XCTAssertEqual(scroll.scrollOffset.y, offset, accuracy: 0.001)
        XCTAssertTrue(fixture.pan(.changed, at: 100.03, translation: -110))
        XCTAssertEqual(scroll.scrollOffset.y, offset + 10, accuracy: 0.001)
        let heldOffset = scroll.scrollOffset.y
        view.holdEdge(.bottom, displacement: 0, movesContent: false, in: scroll)
        XCTAssertEqual(scroll.scrollOffset.y, heldOffset)
        XCTAssertFalse(fixture.motion.glide.owned)
    }

    @MainActor
    func testReleaseFlightSeesHeldEdge() throws {
        let fixture = try EdgeScrollTouchFixture()
        let (view, scroll, motion) = (fixture.view, fixture.scroll, fixture.motion)
        let edge = scroll.maxScrollOffset
        var now = 100.0
        motion.glide.now = { now }
        view.scroll(scroll, toOffset: edge, animated: false)
        view.holdEdge(.bottom, displacement: 50, movesContent: true, in: scroll)
        XCTAssertTrue(fixture.pan(.began, at: now))
        now += 0.01
        XCTAssertTrue(fixture.pan(.changed, at: now, translation: -65))
        XCTAssertGreaterThan(scroll.scrollOffset.y, edge + 50)
        now += 0.01
        XCTAssertTrue(fixture.pan(.ended, at: now, translation: -65))
        XCTAssertEqual(try XCTUnwrap(motion.glide.plan).rest, edge + 50, accuracy: 0.5)
    }
}
#endif
