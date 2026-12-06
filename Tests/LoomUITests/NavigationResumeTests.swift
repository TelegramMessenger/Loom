import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NavigationResumeTests: XCTestCase {
    private func make() throws -> (LoomView, NSWindow, Element, ScrollLayer) {
        let document = try Document(data: LoomCompiler.compile(#"""
        state ids = range(0, 400)
        state tick = 0
        ZStack(alignment: .topLeading) {
            ScrollView {
                List(spacing: 0) {
                    for i in ids key i {
                        Rect().fill(i % 2 == 0 ? "#3366cc" : "#66cc33").frame(height: 40).fillWidth().id("row_\(i)")
                    }
                }.fillWidth()
            }.fillWidth().fillHeight().id("feed")
            Text("tick \(tick)").id("tick")
        }.fillWidth().fillHeight()
        """#).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        return (view, window, scroll, layer)
    }

    private func pump(_ seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
        }
    }

    private func update(_ view: LoomView, _ tick: Int) {
        view.runtime.set("tick", .int(tick))
        view.updateNow()
    }

    func testADocumentUpdateDuringAnAnimatedScrollReportsNoScroll() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        var reports = 0
        _ = view.addScrollObserver { _ in reports += 1 }
        view.scroll(scroll, toOffset: 3000, animated: true, duration: 0.4)
        XCTAssertGreaterThan(reports, 0, "the animated scroll itself is reported")
        pump(0.1)
        XCTAssertNotNil(layer.activeNavigation)
        reports = 0
        update(view, 1)
        XCTAssertEqual(reports, 0, "re-rendering mid-animation is not a scroll")
        XCTAssertEqual(scroll.scrollOffset.y, 3000, accuracy: 0.5)
        XCTAssertEqual(view.element(id: "tick")?.style.text, "tick 1")
    }

    func testDocumentUpdatesKeepTheAnimatedScrollEndTime() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        view.scroll(scroll, toOffset: 3000, animated: true, duration: 0.3)
        let end = try XCTUnwrap(layer.activeNavigation).end
        let deadline = Date().addingTimeInterval(1.5)
        var tick = 0
        while layer.localTime < end + 0.12, Date() < deadline {
            pump(0.03)
            tick += 1
            update(view, tick)
            if let navigation = layer.navigation {
                XCTAssertLessThanOrEqual(navigation.end, end + 0.001, "update \(tick) moved the end of the scroll")
            }
        }
        XCTAssertGreaterThan(tick, 5)
        XCTAssertNil(layer.activeNavigation, "the scroll ended on time while updates kept coming")
        XCTAssertEqual(scroll.scrollOffset.y, 3000, accuracy: 0.5)
    }

    func testAnInstantScrollDuringAnAnimatedScrollIsNotUndoneByTheNextUpdate() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        view.scroll(scroll, toOffset: 3000, animated: true, duration: 0.4)
        pump(0.1)
        XCTAssertNotNil(layer.activeNavigation)
        view.scroll(scroll, toOffset: 600, animated: false)
        XCTAssertEqual(scroll.scrollOffset.y, 600, accuracy: 0.5)
        update(view, 1)
        XCTAssertEqual(scroll.scrollOffset.y, 600, accuracy: 0.5, "the update kept the instant scroll")
        pump(0.5)
        update(view, 2)
        XCTAssertEqual(scroll.scrollOffset.y, 600, accuracy: 0.5)
    }

    func testAnUpdateDuringAnAnimatedScrollStillLandsOnTheTarget() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        view.scroll(scroll, toOffset: 3000, animated: true, duration: 0.3)
        pump(0.08)
        update(view, 1)
        XCTAssertEqual(scroll.scrollOffset.y, 3000, accuracy: 0.5)
        XCTAssertNotNil(layer.activeNavigation, "the resumed scroll is still animating")
        pump(0.4)
        XCTAssertNil(layer.activeNavigation)
        XCTAssertEqual(scroll.scrollOffset.y, 3000, accuracy: 0.5)
    }
}
