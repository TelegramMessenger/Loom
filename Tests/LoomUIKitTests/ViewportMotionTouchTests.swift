#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
import LoomCore
@_spi(LoomBench) @testable import LoomUI

@MainActor
struct ViewportLeafFixture {
    final class Leaf: LoomNativeControl {
        let view: UIView

        @MainActor
        init() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    let host: LoomHost
    let scroll: Element
    let layer: ScrollLayer
    var view: LoomView { host.view }

    init(bottom: Bool = false) throws {
        let anchor = bottom ? "(anchor: .bottom)" : ""
        host = try LoomHost("""
        state items = []
        ScrollView\(anchor) {
            List(spacing: 0) {
                for item in items key item.key {
                    ZStack {
                        Rect().fill("#223344").fillWidth().frame(height: 40).id(item.graphic)
                        Media("leaf").fillWidth().frame(height: 40).id(item.leaf)
                    }.fillWidth()
                }
            }
        }.fillWidth().fillHeight().id("scroll")
        """, size: CGSize(width: 260, height: 280), trust: .app)
        host.view.renderer.flattenRows = false
        host.view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        host.view.hostedViewsFollowScroll = true
        host.view.media = { _, _ in Leaf() }
        host.view.runtime.set("items", Self.items(80))
        host.view.updateNow()
        scroll = try XCTUnwrap(host.view.element(id: "scroll"))
        layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
    }

    static func items(_ count: Int) -> Value {
        .list((0..<count).map { .record(["key": .int($0), "leaf": .string("leaf\($0)"), "graphic": .string("graphic\($0)")]) })
    }

    static func motion(continues: Bool = true, carousel: LoomCarouselPolicy? = nil) -> LoomViewportMotion {
        .init(curve: .curve(.init(kind: .timing("linear"), duration: 1, delay: 0)), duration: 1,
              keepsPlayingThroughUpdates: true, continuesUnderUserScroll: continues, carousel: carousel)
    }

    func jump(_ key: Int, continues: Bool = true, carousel: LoomCarouselPolicy? = nil) {
        view.applyAnchored(in: scroll, target: LoomRowTarget(key: .int(key), edge: .top) { _ in .distance(0) },
                           motion: Self.motion(continues: continues, carousel: carousel)) {}
    }

    func row(_ key: Int) throws -> (graphic: CALayer, leaf: CALayer) {
        let graphic = try XCTUnwrap(view.element(id: "graphic\(key)")?.renderObject as? CALayer)
        let element = try XCTUnwrap(view.element(id: "leaf\(key)"))
        let leaf = try XCTUnwrap(view.nativeView(for: element)?.layer)
        return (graphic, leaf)
    }

    func freeze() -> CFTimeInterval {
        let time = CACurrentMediaTime()
        host.window.layer.speed = 0
        frame(time)
        return time
    }

    func frame(_ time: CFTimeInterval) {
        host.window.layer.timeOffset = time
        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }

    func thaw() {
        host.window.layer.speed = 1
        host.window.layer.timeOffset = 0
    }

    func presented(_ layer: CALayer) throws -> CGRect {
        let current = try XCTUnwrap(layer.presentation())
        let window = try XCTUnwrap(host.window.layer.presentation())
        return current.convert(current.bounds, to: window)
    }

    func assertTogether(_ row: (graphic: CALayer, leaf: CALayer), file: StaticString = #filePath, line: UInt = #line) throws {
        let graphic = try presented(row.graphic)
        let leaf = try presented(row.leaf)
        XCTAssertEqual(graphic.minX, leaf.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(graphic.minY, leaf.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(graphic.height, leaf.height, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(graphic.width, leaf.width, accuracy: 0.5, file: file, line: line)
    }
}

final class ViewportMotionTouchTests: XCTestCase {
    @available(iOS 13.4, *)
    @MainActor
    func testIndirectScrollRegistrationFollowsConfigurationImmediately() throws {
        let f = try ViewportLeafFixture()
        f.view.scrollPan.allowedScrollTypesMask = .discrete
        XCTAssertFalse(f.view.scrollPan.hasInstalledIndirectScrollTypes)
        f.view.touchScrollConfiguration = { _ in .init(indirectInput: .init()) }
        XCTAssertTrue(f.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(f.view.scrollPan.allowedScrollTypesMask, .all)
        f.view.touchScrollConfiguration = nil
        XCTAssertFalse(f.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(f.view.scrollPan.allowedScrollTypesMask, .discrete)
    }

    @available(iOS 13.4, *)
    @MainActor
    func testIndirectScrollRegistrationFollowsRenderedScrolls() throws {
        let host = try LoomHost("""
        state shown = false
        ZStack {
            ScrollView { Rect().frame(height: 800) }.frame(height: 240).id("regular")
            if shown {
                ScrollView { Rect().frame(height: 800) }.frame(height: 240).id("indirect")
            }
        }.fillWidth().fillHeight()
        """)
        let pan = host.view.scrollPan
        let baseline = pan.allowedScrollTypesMask
        host.view.touchScrollConfiguration = { $0.style.id == "indirect" ? .init(indirectInput: .init()) : nil }
        XCTAssertFalse(pan.hasInstalledIndirectScrollTypes)
        host.view.runtime.set("shown", .bool(true))
        host.view.updateNow()
        XCTAssertTrue(pan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(pan.allowedScrollTypesMask, .all)
        host.view.runtime.set("shown", .bool(false))
        host.view.updateNow()
        XCTAssertFalse(pan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(pan.allowedScrollTypesMask, baseline)
    }

    @MainActor
    func testTouchDownDoesNotCatchContinuingMotion() throws {
        let f = try ViewportLeafFixture()
        f.jump(8)
        let track = try XCTUnwrap(f.layer.programmaticScroll)
        let stamp = CACurrentMediaTime()
        XCTAssertTrue(f.view.replayTouchContact(in: f.scroll, phase: .began, location: CGPoint(x: 72, y: 96), timestamp: stamp))
        XCTAssertFalse(f.view.lastTouchCaughtMovingContent)
        XCTAssertTrue(f.layer.programmaticScroll === track)
        _ = f.view.replayTouchContact(in: f.scroll, phase: .ended, location: nil, timestamp: stamp + 0.02)
    }

    @MainActor
    func testDragMovesModelBeneathTrack() throws {
        let f = try ViewportLeafFixture()
        f.jump(8)
        let track = try XCTUnwrap(f.layer.programmaticScroll)
        let old = f.scroll.scrollOffset.y
        let clock = CACurrentMediaTime()
        XCTAssertTrue(f.view.replayTouchScroll(in: f.scroll, phase: .began, translation: .zero, timestamp: clock, velocity: .zero))
        XCTAssertTrue(f.view.replayTouchScroll(in: f.scroll, phase: .changed, translation: CGPoint(x: 0, y: -30),
                                              timestamp: clock + 0.02, velocity: CGPoint(x: 0, y: -100)))
        XCTAssertEqual(f.scroll.scrollOffset.y, old + 30, accuracy: 0.5)
        XCTAssertTrue(f.layer.programmaticScroll === track)
        _ = f.view.replayTouchScroll(in: f.scroll, phase: .cancelled, translation: .zero, timestamp: clock + 0.03, velocity: .zero)
    }

    @MainActor
    func testDefaultTouchCatchesMotion() throws {
        let f = try ViewportLeafFixture()
        f.jump(8, continues: false)
        let stamp = CACurrentMediaTime()
        XCTAssertTrue(f.view.replayTouchContact(in: f.scroll, phase: .began, location: CGPoint(x: 72, y: 96), timestamp: stamp))
        XCTAssertNil(f.layer.programmaticScroll)
        _ = f.view.replayTouchContact(in: f.scroll, phase: .ended, location: nil, timestamp: stamp + 0.02)
    }

    @MainActor
    func testHostedLeafWindowFrameFollowsTrackPerFrame() throws {
        let f = try ViewportLeafFixture()
        let start = f.freeze()
        defer { f.thaw() }
        f.jump(4)
        let row = try f.row(4)
        for index in 0...10 {
            f.frame(start + Double(index) / 10)
            try f.assertTogether(row)
        }
    }

    @MainActor
    func testStripNativesStayParkedAndFollowTrackPerFrame() throws {
        let f = try ViewportLeafFixture()
        let row = try f.row(2)
        let start = f.freeze()
        defer { f.thaw() }
        f.jump(60, carousel: .init(margin: 160, entry: .fromBottom, fadesEnteringRows: false))
        for index in 0..<10 {
            let time = start + Double(index) / 10
            f.frame(time)
            try f.assertTogether(row)
            if index == 2 {
                let before = try f.presented(row.leaf)
                f.view.scrollByUser(f.scroll, by: 24)
                f.frame(time)
                XCTAssertEqual(try f.presented(row.leaf).minY, before.minY, accuracy: 0.5)
                try f.assertTogether(row)
            }
        }
    }
}
#endif
