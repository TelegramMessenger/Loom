import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NavigationResumeTests: XCTestCase {
    private func make() throws -> (LoomView, NSWindow, Element, ScrollLayer) {
        let view = try loomView(#"""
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
        """#, width: 300, height: 400, encoded: true)
        let window = makeWindow(view, style: [.titled])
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

    func testFarFlightHitsTheMovingRowAndReplacesItsTrack() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        let linear = LoomTiming.named("linear")
        view.scroll(scroll, toOffset: 3200, animated: true, duration: 10, timing: linear)
        XCTAssertEqual(scroll.scrollOffset.y, 3200)
        XCTAssertEqual(layer.content.position.y, -3200)
        let hit = view.hit(scroll, CGPoint(x: 100, y: 20)) { $0.style.id.hasPrefix("row_") == true }
        XCTAssertEqual(hit?.0.style.id, "row_70")
        let before = scroll.scrollOffset.y + layer.residualOffsetY()
        view.scroll(scroll, toOffset: 3000, animated: true, duration: 10, timing: linear)
        XCTAssertEqual(layer.content.animationKeys()?.filter { $0.hasPrefix(ScrollLayer.residualPrefix) }.count, 1)
        XCTAssertEqual(scroll.scrollOffset.y + layer.residualOffsetY(), before, accuracy: 2)
        view.scroll(scroll, toOffset: 0, animated: false)
        XCTAssertFalse(layer.hasResiduals)
    }

    func testFlightSamplesOnlyThePreparedWindows() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        layer.content.speed = 0
        layer.content.timeOffset = 10
        view.scroll(scroll, toOffset: 12000, animated: true, duration: 1, timing: .named("linear"))
        let renders = view.renderer.renders
        let measures = view.layoutEngine.measureCount
        XCTAssertNil(view.element(id: "row_150"))
        for frame in 0..<60 {
            layer.content.timeOffset = 10 + Double(frame) / 60
            let expected = 11600 + CGFloat(frame) * 400 / 60
            XCTAssertEqual(view.visualScrollOffset(of: scroll).y, expected, accuracy: 0.01)
            XCTAssertEqual(scroll.scrollOffset.y, 12000)
            XCTAssertEqual(view.renderer.renders, renders)
            XCTAssertEqual(view.layoutEngine.measureCount, measures)
        }
        XCTAssertEqual(layer.content.animationKeys()?.filter { $0.hasPrefix(ScrollLayer.residualPrefix) }.count, 1)
    }

    func testRepeatedDestinationJoinsTheExistingFlight() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        view.scroll(scroll, toOffset: 3200, animated: true, duration: 2)
        let key = try XCTUnwrap(layer.activeNavigation).key
        var delay: Double?
        view.scheduleScrollCompletion = { interval, _ in delay = interval }
        var completed = false
        view.scroll(scroll, toOffset: 3200, animated: true) { _ in completed = true }
        XCTAssertFalse(completed)
        XCTAssertGreaterThan(try XCTUnwrap(delay), 1)
        XCTAssertEqual(layer.activeNavigation?.key, key)
    }

    func testBottomFlightRetargetsOnInsertWithoutMovingItsDeadline() throws {
        let (view, window, scroll, layer) = try make()
        defer { window.close() }
        view.scroll(scroll, toOffset: scroll.maxScrollOffset, animated: true, duration: 2, timing: .named("linear"))
        let end = try XCTUnwrap(layer.activeNavigation).end
        let before = scroll.scrollOffset.y + layer.residualOffsetY()
        view.runtime.set("ids", .list((0..<401).map { .int($0) }))
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(layer.activeNavigation).end, end, accuracy: 0.001)
        XCTAssertEqual(scroll.scrollOffset.y + layer.residualOffsetY(), before, accuracy: 10)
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
        let display = ListTestRenderer.offscreen(view.layer)
        defer { withExtendedLifetime(display) {} }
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
