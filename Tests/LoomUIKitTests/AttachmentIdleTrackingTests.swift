#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
@testable import LoomCore
import LoomPlatform
@_spi(LoomBench) @testable import LoomUI

final class AttachmentIdleTrackingTests: XCTestCase {
    private final class FillLeaf: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class Clock {
        var time = 100.0
        var work: [(Double, () -> Void)] = []

        func install(on view: LoomView) {
            view.attachmentClock = { self.time }
            view.scheduleScrollCompletion = { delay, run in self.work.append((self.time + delay, run)) }
        }

        func advance(_ interval: Double) {
            let target = time + interval
            while let index = work.indices.min(by: { work[$0].0 < work[$1].0 }), work[index].0 <= target {
                let next = work.remove(at: index)
                time = next.0
                next.1()
            }
            time = target
        }
    }

    private static let source = #"""
    state rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14]
    ScrollView {
        List(spacing: 0) {
            for row in rows key row {
                ZStack(alignment: .topLeading) {
                    Media("row:\(row)").frame(width: 280, height: 60)
                    if row == 0 {
                        ZStack(alignment: .center) {
                            Media("pillFill").frame(width: 96, height: 24).id("pillFill")
                            Rect().frame(width: 56, height: 14).fill("#ff0000").id("pillLabel")
                        }.frame(width: 96, height: 24)
                            .attach(id: "band", through: 11, edge: .top, floating: true,
                                    idle: ["delay": 0.3, "fadeIn": 0.3, "fadeOut": 0.4, "drivesOpacity": true])
                    }
                }.frame(width: 280, height: 60)
            }
        }
    }.frame(width: 300, height: 240).id("scroll")
    """#

    @MainActor
    private func makeScene(initialOffset: CGFloat = 180) throws -> (
        host: LoomHost,
        scroll: Element,
        placement: LoomAttachmentLayer,
        pillFill: UIView,
        proxyView: UIView,
        clock: Clock
    ) {
        let host = try LoomHost(Self.source, size: CGSize(width: 300, height: 240), trust: .app)
        let view = host.view
        var leaves: [String: FillLeaf] = [:]
        view.mediaFollowsScroll = true
        view.liftsContentOverMedia = true
        view.liftedContentFollowsRow = true
        view.media = { element, _ in
            let leaf = FillLeaf()
            leaves[element.style.image] = leaf
            return leaf
        }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let clock = Clock()
        clock.install(on: view)
        view.setGlideReplayClock { clock.time }
        view.scroll(scroll, toOffset: initialOffset, animated: false)
        view.updateNow()
        CATransaction.flush()
        let scrollLayer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let placement = try XCTUnwrap(scrollLayer.attachments[.string("band")])
        let pillFill = try XCTUnwrap(leaves["pillFill"]?.view)
        let label = try XCTUnwrap(view.element(id: "pillLabel"))
        let anchor = try XCTUnwrap(view.renderer.scrollRaised[ObjectIdentifier(label)])
        let proxyView = try XCTUnwrap(anchor.attachmentProxy?.view)
        return (host, scroll, placement, pillFill, proxyView, clock)
    }

    @MainActor
    func testExpiryWhileTrackingKeepsVisible() throws {
        let scene = try makeScene(initialOffset: 180)
        let view = scene.host.view
        defer { view.setGlideReplayClock(nil) }

        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.parked, true)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, false)
        XCTAssertEqual(scene.placement.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(scene.pillFill.alpha, 0, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 0, accuracy: 0.001)

        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .began, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.pillFill.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(scene.placement.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)
        XCTAssertEqual(scene.pillFill.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)
        XCTAssertEqual(scene.proxyView.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)

        scene.clock.advance(0.5)
        XCTAssertTrue(scene.clock.work.isEmpty, "timer fired and cleared while tracking")
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.pillFill.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)

        scene.clock.advance(1.0)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)

        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .ended, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        scene.clock.advance(0.29)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)

        scene.clock.advance(0.02)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, false)
        XCTAssertEqual(scene.placement.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(scene.pillFill.alpha, 0, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 0, accuracy: 0.001)
        XCTAssertEqual(scene.placement.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
        XCTAssertEqual(scene.pillFill.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
        XCTAssertEqual(scene.proxyView.layer.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
    }

    @MainActor
    func testDragCancelRearmsAndHidesAfterDelay() throws {
        let scene = try makeScene(initialOffset: 180)
        let view = scene.host.view
        defer { view.setGlideReplayClock(nil) }

        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .began, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        scene.clock.advance(0.6)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)

        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .cancelled, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        scene.clock.advance(0.29)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, true)

        scene.clock.advance(0.02)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, false)
        XCTAssertEqual(scene.placement.opacity, 0, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 0, accuracy: 0.001)
    }

    @MainActor
    func testInFlowAttachmentStaysVisibleWhenTimerExpires() throws {
        let scene = try makeScene(initialOffset: 0)
        let view = scene.host.view
        defer { view.setGlideReplayClock(nil) }

        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.parked, false)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)

        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .began, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        XCTAssertTrue(view.replayTouchScroll(in: scene.scroll, phase: .ended, translation: .zero, timestamp: scene.clock.time, velocity: .zero))
        scene.clock.advance(0.35)
        XCTAssertEqual(view.attachmentState(id: .string("band"), in: scene.scroll)?.flashing, false)
        XCTAssertEqual(scene.placement.opacity, 1, accuracy: 0.001)
        XCTAssertEqual(scene.proxyView.alpha, 1, accuracy: 0.001)
        XCTAssertNil(scene.proxyView.layer.animation(forKey: LoomAttachmentLayer.opacityKey))
    }
}
#endif
