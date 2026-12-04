#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class TouchRevealArbitrationTests: XCTestCase {
    private static let document = """
    state infoTaps = 0
    state actions = 0
    ScrollView {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Rect().fill(.card).frame(width: 252, height: 62)
                Text("i").padding(12).frame(width: 48, height: 62).onTap { infoTaps += 1 }.id("info")
            }.frame(width: 300, height: 62).id("row")
                .reveal(trailing: [["id": "delete", "title": "Delete", "destructive": true]], edge: 44) { actions += 1 }
            Rect().frame(width: 300, height: 900)
        }
    }
    """

    func testDefaultRevealUsesTheTrailingTouchOriginAndLeavesTheMiddleToPaging() throws {
        let document = """
        state page = 0
        Pager(selection: $page) {
            ScrollView {
                VStack(spacing: 0) {
                    Rect().fill(.card).frame(width: 402, height: 76).id("row")
                        .reveal(trailing: [["id": "hide", "title": "Hide"]], edge: 60) { emit("option", action) }
                    Rect().frame(width: 402, height: 800)
                }
            }.frame(width: 402, height: 400).id("scroll")
            Rect().fill(.background).frame(width: 402, height: 400)
        }.frame(width: 402, height: 400).id("pages")
        """
        for x: CGFloat in [385, 201] {
            let host = try LoomHost(document, size: CGSize(width: 402, height: 400))
            let view = host.view
            view.touchScrollConfiguration = { $0.style.id == "scroll" ? LoomTouchScrollConfiguration() : nil }
            XCTAssertFalse(view.revealPanClaimsDescendants)
            let row = try host.frame(of: "row")
            let start = CGPoint(x: x, y: row.midY)
            let fromEdge = x == 385
            let pan = ScriptedPan()
            pan.physicalOrigin = start
            pan.start = view.convert(start, to: nil)
            pan.state = .began
            pan.travel.x = -50
            XCTAssertNil(view.revealElement(at: CGPoint(x: x - 50, y: row.midY)))
            XCTAssertTrue(view.takesPan(pan))
            view.panned(pan)
            pan.state = .changed
            pan.travel.x = -120
            view.panned(pan)
            if fromEdge {
                XCTAssertEqual(view.revealSession?.element?.style.id, "row")
                XCTAssertFalse(view.paging.isPaging)
            } else {
                XCTAssertNil(view.revealSession)
                XCTAssertTrue(view.paging.isPaging)
                let pages = try XCTUnwrap(view.element(id: "pages"))
                let neighbor = try XCTUnwrap(pages.layoutChildren.dropFirst().first)
                XCTAssertTrue(neighbor.rendered)
                XCTAssertEqual(pages.scrollOffset.x, 0)
                pan.travel.x = -52
                view.panned(pan)
                XCTAssertEqual(pages.scrollOffset.x, 172)
                XCTAssertNil(view.revealSession)
            }
            pan.state = .ended
            pan.travel = .zero
            view.panned(pan)
            XCTAssertEqual(view.isRevealOpen, fromEdge)
            XCTAssertEqual(view.runtime.value(of: "page")?.asInt, fromEdge ? 0 : 1)
        }
    }

    func testHorizontalPanOnPaddedInfoClaimsTheRowAndCancelsItsPress() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        view.revealPanClaimsDescendants = true
        view.revealScrollInverted = { true }
        let info = try host.frame(of: "info")
        let start = CGPoint(x: info.midX, y: info.midY)
        view.touchPressBegan(host.event(.leftMouseDown, at: start))
        let held = try XCTUnwrap(view.heldPress?.delivery)

        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.travel = CGPoint(x: -28, y: 2)
        pan.state = .began
        XCTAssertTrue(view.takesPan(pan))
        view.panned(pan)
        let session = try XCTUnwrap(view.revealSession)
        XCTAssertEqual(session.element?.style.id, "row")
        XCTAssertTrue(session.tracking)
        XCTAssertNil(view.pressed)
        XCTAssertNil(view.heldPress)
        XCTAssertTrue(held.isCancelled)

        pan.travel = CGPoint(x: -80, y: 0)
        pan.speed = CGPoint(x: -250, y: 0)
        pan.state = .changed
        view.panned(pan)
        XCTAssertEqual(session.lastTranslation, -80)
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        view.updateNow()
        XCTAssertFalse(session.tracking)
        XCTAssertTrue(view.isRevealOpen)
        XCTAssertNil(view.momentum)
        XCTAssertEqual(view.runtime.value(of: "infoTaps")?.asInt, 0)
        XCTAssertEqual(view.runtime.value(of: "actions")?.asInt, 0)
    }

    func testOptedInInfoStillTapsAndAVerticalPanScrolls() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        view.revealPanClaimsDescendants = true
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        view.touchPressDelay = 0
        let info = try host.frame(of: "info")
        let start = CGPoint(x: info.midX, y: info.midY)
        view.touchPressBegan(host.event(.leftMouseDown, at: start))
        view.touchPressEnded(host.event(.leftMouseUp, at: start))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "infoTaps")?.asInt, 1)

        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.travel = CGPoint(x: -2, y: -28)
        pan.state = .began
        XCTAssertTrue(view.takesPan(pan))
        view.panned(pan)
        pan.travel = CGPoint(x: 0, y: -24)
        pan.state = .changed
        view.panned(pan)
        XCTAssertGreaterThan(try XCTUnwrap(view.layerScrollMotion.latched).scrollOffset.y, 0)
        XCTAssertNil(view.revealSession)
        pan.travel = .zero
        pan.state = .cancelled
        view.panned(pan)
    }

    func testTheExistingHorizontalStartOptionAloneDoesNotClaimDescendants() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        view.requiresHorizontalRevealStart = true
        let info = try host.frame(of: "info")
        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: info.midX, y: info.midY), to: nil)
        pan.state = .began
        pan.travel.x = -28
        view.panned(pan)
        pan.state = .changed
        pan.travel.x = -80
        view.panned(pan)
        XCTAssertFalse(view.revealPanClaimsDescendants)
        XCTAssertNil(view.revealSession)
    }

    func testHorizontalScrollerInsideTheRowKeepsItsPan() throws {
        let host = try LoomHost("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                Rect().frame(width: 800, height: 62)
            }.frame(width: 300, height: 62).id("strip")
        }.frame(width: 300, height: 62).id("row")
            .reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
        """)
        let view = host.view
        view.revealPanClaimsDescendants = true
        let strip = try XCTUnwrap(view.element(id: "strip"))
        let frame = try host.frame(of: "strip")
        let start = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertTrue(view.horizontalScroll(at: start) === strip)
        XCTAssertEqual(view.revealElement(at: start)?.style.id, "row")
        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.state = .began
        pan.travel.x = -20
        view.panned(pan)
        pan.state = .changed
        pan.travel.x = -64
        view.panned(pan)
        XCTAssertEqual(strip.scrollOffset.x, 64)
        XCTAssertNil(view.revealSession)
    }

    func testSliderInsideTheRowKeepsItsDrag() throws {
        let host = try LoomHost("""
        state level = 0.0
        VStack {
            Slider(value: $level).frame(width: 220, height: 40).id("slider")
        }.frame(width: 300, height: 62).reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
        """)
        let view = host.view
        view.revealPanClaimsDescendants = true
        let slider = try host.frame(of: "slider")
        let start = CGPoint(x: slider.midX, y: slider.midY)
        view.touchPressBegan(host.event(.leftMouseDown, at: start))
        XCTAssertEqual(view.dragging?.style.id, "slider")
        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.travel.x = 50
        XCTAssertTrue(view.revealPanYields(at: start, horizontalTravel: pan.travel.x))
        XCTAssertFalse(view.gestureRecognizerShouldBegin(pan))
        let before = try XCTUnwrap(view.runtime.value(of: "level")?.asDouble)
        view.touchPressMoved(host.event(.leftMouseDragged, at: CGPoint(x: start.x + 50, y: start.y)))
        view.updateNow()
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "level")?.asDouble), before)
        XCTAssertNil(view.revealSession)
    }

    func testPagerInsideTheRowKeepsItsPan() throws {
        let host = try LoomHost("""
        state page = 0
        VStack(spacing: 0) {
            Pager(selection: $page) {
                Rect().fill(.card).frame(width: 300, height: 72)
                Rect().fill(.background).frame(width: 300, height: 72)
            }.frame(width: 300, height: 72).id("pages")
        }.reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
        """)
        let view = host.view
        view.revealPanClaimsDescendants = true
        let pager = try XCTUnwrap(view.element(id: "pages"))
        let frame = try host.frame(of: "pages")
        let start = CGPoint(x: frame.midX, y: frame.midY)
        let direction: CGFloat = LoomNavigationView.isScrollInverted ? -1 : 1
        XCTAssertTrue(view.revealPanYields(at: start, horizontalTravel: direction * 18))
        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.travel.x = direction * 18
        pan.state = .began
        view.panned(pan)
        pan.travel.x = direction * 66
        pan.state = .changed
        view.panned(pan)
        XCTAssertTrue(view.paging.isPaging)
        let neighbor = try XCTUnwrap(pager.layoutChildren.dropFirst().first)
        XCTAssertTrue(neighbor.rendered)
        XCTAssertEqual(pager.scrollOffset.x, 0)
        pan.travel.x = direction * 54
        view.panned(pan)
        XCTAssertEqual(pager.scrollOffset.x, 120)
        XCTAssertNil(view.revealSession)
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
    }

    func testDescendantSwipeHandlerKeepsItsPan() throws {
        let host = try LoomHost("""
        state swipes = 0
        VStack {
            Rect().frame(width: 300, height: 72).id("swipe").onSwipe { swipes += 1 }
        }.reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
        """)
        let view = host.view
        view.revealPanClaimsDescendants = true
        let frame = try host.frame(of: "swipe")
        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        pan.travel.x = -18
        pan.state = .began
        view.panned(pan)
        pan.travel.x = -70
        pan.state = .changed
        view.panned(pan)
        XCTAssertNil(view.revealSession)
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "swipes")?.asInt, 1)
    }

    func testNativeDragTrackingInsideTheRowTakesPriority() throws {
        let host = try LoomHost("""
        VStack {
            ColorPicker(color: "#2481cc").frame(width: 300, height: 200).id("picker").onChange { emit("color", newValue) }
        }.reveal(trailing: [["id": "pin", "title": "Pin"]]) { emit("option", action) }
        """, trust: .app)
        let view = host.view
        view.revealPanClaimsDescendants = true
        let element = try XCTUnwrap(view.element(id: "picker"))
        let picker = try XCTUnwrap((view.nativeControl(for: element) as? LoomColorPickerControl)?.picker)
        let frame = try host.frame(of: "picker")
        let start = CGPoint(x: frame.midX, y: frame.midY)
        let hit = view.hitTest(start, with: nil)
        XCTAssertTrue(hit === picker)
        XCTAssertTrue(view.nativeTracksDrag(from: hit, at: view.convert(start, to: nil)))
        XCTAssertTrue(view.revealPanYields(at: start, horizontalTravel: -24))

        let pan = ScriptedPan()
        pan.start = view.convert(start, to: nil)
        pan.travel.x = -24
        pan.state = .began
        view.panned(pan)
        pan.travel.x = -64
        pan.state = .changed
        view.panned(pan)
        XCTAssertNil(view.revealSession)
    }
}
#endif
