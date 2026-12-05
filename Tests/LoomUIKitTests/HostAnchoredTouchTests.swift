#if os(iOS) && (DEBUG || LOOM_BENCH)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class HostAnchoredTouchTests: XCTestCase {
    private static let source = """
    state rows = []
    ScrollView {
        List(spacing: 0) {
            for row in rows key row {
                Rect().fill("#336699").frame(height: 40).fillWidth()
            }
        }
    }.fillHeight().id("scroll")
    """

    @MainActor
    private func fixture() throws -> (LoomHost, Element, ScrollLayer) {
        let host = try LoomHost(Self.source, trust: .app)
        host.view.runtime.set("rows", .list((0..<100).map(Value.int)))
        host.view.updateNow()
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let scroll = try XCTUnwrap(host.view.element(id: "scroll"))
        host.view.scroll(scroll, toOffset: 600, animated: false)
        return (host, scroll, try XCTUnwrap(scroll.renderObject as? ScrollLayer))
    }

    @MainActor
    private func bottom(_ key: Int, view: LoomView, scroll: Element) throws -> CGFloat {
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let index = try XCTUnwrap(view.runtime.lazyIndex(of: .int(key), in: list))
        let (_, top) = try XCTUnwrap(view.verticalListTop(list))
        return top + list.rowOffsets[index] + list.rowHeightList[index] - scroll.scrollOffset.y
    }

    @MainActor
    func testPrependDuringDragKeepsFingerMapping() throws {
        let (host, scroll, _) = try fixture()
        let view = host.view
        let time = CACurrentMediaTime()
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: .zero))
        let y = try bottom(18, view: view, scroll: scroll)
        view.applyAnchored(in: scroll, anchor: .row(key: .int(18), offsetFromInsetEdge: scroll.frame.height - y, edge: .bottom)) {
            view.runtime.set("rows", .list((-44..<100).map(Value.int)))
        }
        XCTAssertEqual(try bottom(18, view: view, scroll: scroll), y, accuracy: 0.5)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .changed, translation: CGPoint(x: 0, y: -22), timestamp: time + 0.02, velocity: .zero))
        XCTAssertEqual(try bottom(18, view: view, scroll: scroll), y - 22, accuracy: 0.5)
    }

    @MainActor
    func testPrependDuringGlideTranslatesTrack() throws {
        let (host, scroll, layer) = try fixture()
        let view = host.view
        let time = CACurrentMediaTime()
        view.setGlideReplayClock { time }
        defer { view.setGlideReplayClock(nil) }
        let velocity = CGPoint(x: 0, y: -1200)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: .zero, timestamp: time, velocity: velocity))
        let old = try XCTUnwrap(layer.glideTrack)
        let y = try bottom(18, view: view, scroll: scroll)
        view.applyAnchored(in: scroll, anchor: .row(key: .int(18), offsetFromInsetEdge: scroll.frame.height - y, edge: .bottom)) {
            view.runtime.set("rows", .list((-44..<100).map(Value.int)))
        }
        let new = try XCTUnwrap(layer.glideTrack)
        let phase = layer.content.convertTime(time, from: nil)
        XCTAssertEqual(new.offset(at: phase) - old.offset(at: phase), 44 * 40, accuracy: 0.5)
    }

    @MainActor
    func testInsetChangeUnderFingerIsNotCompensated() throws {
        let (host, scroll, _) = try fixture()
        let view = host.view
        let time = CACurrentMediaTime()
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: .zero))
        let y = try bottom(18, view: view, scroll: scroll)
        view.applyAnchored(in: scroll, anchor: .row(key: .int(18), offsetFromInsetEdge: scroll.frame.height - y, edge: .bottom),
                           insets: .init(top: 0, bottom: 70), compensatesInsets: false) {}
        XCTAssertEqual(try bottom(18, view: view, scroll: scroll), y, accuracy: 0.5)
        XCTAssertEqual(scroll.contentInsetBottom, 70)
    }

    @MainActor
    func testUndeclaredNewestEdgeDoesNotStopFlight() throws {
        let (host, scroll, _) = try fixture()
        let view = host.view
        let edge = scroll.maxScrollOffset
        view.scroll(scroll, toOffset: edge, animated: false)
        view.setDeclaredEdges(top: true, bottom: false, in: scroll)
        let time = CACurrentMediaTime()
        view.setGlideReplayClock { time }
        defer { view.setGlideReplayClock(nil) }
        let velocity = CGPoint(x: 0, y: -1400)
        var projected: CGFloat?
        view.targetForScrollRelease = { _, _, target in
            projected = target
            return edge + 75
        }
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: .zero, timestamp: time, velocity: velocity))
        let plan = try XCTUnwrap(view.layerScrollMotion.glide.plan)
        XCTAssertTrue(plan.maxOpen)
        XCTAssertGreaterThan(try XCTUnwrap(projected), edge)
        XCTAssertEqual(plan.rest, edge + 75, accuracy: 0.5)
        XCTAssertNil(plan.bounceTime)
    }

    @MainActor
    func testDragCrossesBothOpenEdgesWithoutStretch() throws {
        for top in [true, false] {
            let (host, scroll, _) = try fixture()
            let view = host.view
            let edge = top ? 0 : scroll.maxScrollOffset
            view.scroll(scroll, toOffset: edge, animated: false)
            view.setDeclaredEdges(top: !top, bottom: top, in: scroll)
            let time = CACurrentMediaTime()
            XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: .zero))
            let translation: CGFloat = top ? 40 : -40
            XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .changed, translation: CGPoint(x: 0, y: translation),
                                                 timestamp: time + 0.01, velocity: .zero))
            XCTAssertEqual(scroll.scrollOffset.y, edge - translation, accuracy: 0.5)
            XCTAssertEqual(view.overscroll(of: scroll), 0)
        }
    }

    @MainActor
    func testDefaultTouchCatchesMotion() throws {
        let (host, scroll, _) = try fixture()
        let view = host.view
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        view.scroll(scroll, toOffset: 900, positionAnimation: { correction in
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.duration = 0.5
            return animation
        })
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertNil(try XCTUnwrap(layer.programmaticScroll).viewport)
        let point = CGPoint(x: 100, y: 100)
        XCTAssertTrue(view.scrollForTouchDownCatch(at: point) === scroll)
        let touch = LoomReplayedTouchContact(scroll: scroll, pointInWindow: view.convert(point, to: nil), timestamp: CACurrentMediaTime())
        view.scrollPan.noteTouchDown(touch)
        XCTAssertTrue(view.lastTouchCaughtMovingContent)
        XCTAssertNil((scroll.renderObject as? ScrollLayer)?.programmaticScroll)
        view.scrollPan.noteTouchUp(touch, scrolled: false)
    }

    @MainActor
    func testMotionCanContinueUnderTouch() throws {
        let (host, scroll, _) = try fixture()
        let view = host.view
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        let curve = LoomCurve(kind: .timing("linear"), duration: 0.5, delay: 0)
        view.applyAnchored(in: scroll, anchor: .edge(.bottom),
                           motion: LoomViewportMotion(curve: .curve(curve), duration: 0.5, continuesUnderTouch: true)) {}
        XCTAssertTrue(view.viewportMotionInFlight(in: scroll))
        let point = CGPoint(x: 100, y: 100)
        XCTAssertNil(view.scrollForTouchDownCatch(at: point))
        let touch = LoomReplayedTouchContact(scroll: scroll, pointInWindow: view.convert(point, to: nil), timestamp: CACurrentMediaTime())
        view.scrollPan.noteTouchDown(touch)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero,
                                             timestamp: touch.timestamp, velocity: .zero))
        XCTAssertTrue(view.viewportMotionInFlight(in: scroll))
    }
}
#endif
