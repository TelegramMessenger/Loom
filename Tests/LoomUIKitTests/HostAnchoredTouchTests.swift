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
        view.scroll(scroll, toOffset: scroll.maxScrollOffset - 35, animated: false)
        view.setDeclaredEdges(top: true, bottom: false, in: scroll)
        let time = CACurrentMediaTime()
        view.setGlideReplayClock { time }
        defer { view.setGlideReplayClock(nil) }
        let velocity = CGPoint(x: 0, y: -1400)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: .zero, timestamp: time, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: .zero, timestamp: time, velocity: velocity))
        let plan = try XCTUnwrap(view.layerScrollMotion.glide.plan)
        XCTAssertGreaterThan(plan.rest, scroll.maxScrollOffset)
        XCTAssertNil(plan.bounceTime)
    }
}
#endif
