import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RadialProgressViewportTests: XCTestCase {
    private func loading() throws -> (view: LoomView, window: NSWindow, scroll: Element) {
        let document = try Document(data: LoomCompiler.compile("""
        state p = 0.1
        ScrollView {
            VStack(spacing: 0) {
                RadialProgress("fetching", progress: p).frame(width: 40, height: 40).background("#00000099").id("near")
                Rectangle().frame(width: 40, height: 300)
                RadialProgress("fetching", progress: p).frame(width: 40, height: 40).background("#00000099").id("far")
                Rectangle().frame(width: 40, height: 300)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.scroll(scroll, toOffset: 340, animated: false)
        view.updateNow()
        view.scroll(scroll, toOffset: 0, animated: false)
        view.updateNow()
        return (view, window, scroll)
    }

    private func ring(_ id: String, in view: LoomView) throws -> RadialProgressLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? RadialProgressLayer)
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }

    func testOnlyRingsNearTheViewportAreRedrawn() throws {
        let (view, window, scroll) = try loading()
        defer { close(window) }
        let near = try ring("near", in: view), far = try ring("far", in: view)
        view.runtime.set("p", .double(0.9))
        view.updateNow()
        XCTAssertTrue(near.isTicking)
        XCTAssertTrue(far.isTicking)
        let clock = try XCTUnwrap(view.frameClock)
        let before = (near: near.ticks, far: far.ticks, part: far.arc.part)
        clock.deliver(CACurrentMediaTime())
        XCTAssertEqual(near.ticks, before.near + 1)
        XCTAssertEqual(far.ticks, before.far)
        XCTAssertEqual(far.arc.part, before.part)

        view.scroll(scroll, toOffset: 340, animated: false)
        view.updateNow()
        let away = near.ticks
        Thread.sleep(forTimeInterval: 0.05)
        clock.deliver(CACurrentMediaTime())
        XCTAssertEqual(near.ticks, away)
        XCTAssertEqual(far.ticks, before.far + 1)
        XCTAssertNotEqual(far.arc.part, before.part)
    }

    func testRingThatFinishesAwayFromTheViewportSettles() throws {
        let (view, window, _) = try loading()
        defer { close(window) }
        let near = try ring("near", in: view), far = try ring("far", in: view)
        view.runtime.set("p", .double(0.9))
        view.updateNow()
        let clock = try XCTUnwrap(view.frameClock)
        clock.deliver(CACurrentMediaTime())
        XCTAssertTrue(far.isTicking)
        Thread.sleep(forTimeInterval: max(0, max(near.horizon, far.horizon) - CACurrentMediaTime()) + 0.01)
        clock.deliver(CACurrentMediaTime())
        XCTAssertFalse(near.isTicking)
        XCTAssertFalse(far.isTicking)
        XCTAssertEqual(far.arc.part, .ring(RadialRingKey(alpha: 1, progress: 0.9)))
        XCTAssertEqual(far.arc.part, near.arc.part)
        XCTAssertEqual(clock.subscriberCount, 0)
    }

    func testRingOutsideTheViewsLayerTreeKeepsTicking() throws {
        let (view, window, _) = try loading()
        defer { close(window) }
        let far = try ring("far", in: view)
        view.runtime.set("p", .double(0.9))
        view.updateNow()
        XCTAssertTrue(far.isTicking)
        CALayer().addSublayer(far)
        let before = far.ticks
        try XCTUnwrap(view.frameClock).deliver(CACurrentMediaTime())
        XCTAssertEqual(far.ticks, before + 1)
    }
}
