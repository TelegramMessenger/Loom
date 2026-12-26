#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class PagerWheelTests: XCTestCase {
    private final class Wheel: LoomInputEvent {
        let eventKind = LoomEventKind.scroll, eventWindow: LoomHostWindow? = nil
        let eventPhase: LoomEventPhase, eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
        let rawScrollDelta = (x: 0.0, y: 0.0, count: 0)
        let timestamp: TimeInterval, locationInWindow: CGPoint
        let eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat = 0, magnification: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
        let rotation: Float = 0, keyCode: UInt16 = 0
        let characters: String? = nil, charactersIgnoringModifiers: String? = nil

        init(_ travel: CGFloat, _ phase: LoomEventPhase, y: CGFloat, time: TimeInterval) {
            (scrollingDeltaX, eventPhase, locationInWindow, timestamp) = (LoomView.isScrollInverted ? -travel : travel, phase, CGPoint(x: 150, y: y), time)
        }
    }

    private let size = CGSize(width: 300, height: 100)
    private var window: LoomViewWindow!
    private var stage: DesktopStage!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let drew = Desktop.drawsFrames
        addTeardownBlock { Desktop.drawsFrames = drew }
        prepareDesktopText()
        Desktop.drawsFrames = true
        DesktopStage.install()
        window = LoomViewWindow(size: size)
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
    }

    override func tearDown() {
        Desktop.leaveStage()
        (window, stage) = (nil, nil)
        super.tearDown()
    }

    private func show(_ source: String, id: String = "pager") throws -> (view: LoomView, element: Element) {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        draw(at: 0)
        return (view, try XCTUnwrap(view.element(id: id)))
    }

    private func draw(at time: Double) {
        LoomHostMotion.now = { time }
        stage.arrange(in: size, scale: 1, time: time)
        stage.screen.frame(size, scale: 1, time: time)
    }

    private func swipe(_ view: LoomView, _ travel: [CGFloat], from time: Double, y: CGFloat = 75) {
        _ = view.pagerWheel(Wheel(0, .began, y: y, time: time))
        for (index, dx) in travel.enumerated() { _ = view.pagerWheel(Wheel(dx, .changed, y: y, time: time + 0.01 * Double(index + 1))) }
    }

    private func lift(_ view: LoomView, at time: Double) { _ = view.pagerWheel(Wheel(0, .ended, y: 75, time: time)) }

    func testASecondSwipeTakesThePageOutOfItsGlide() throws {
        let (view, pager) = try show("""
        state page = 0
        Pager(selection: $page) { Rect(); Rect(); Rect() }.frame(width: 300, height: 100).id("pager")
        """)
        swipe(view, [60, 60], from: 1)
        lift(view, at: 2)
        draw(at: 2)
        draw(at: 2.05)
        let shown = pager.scrollOffset.x
        XCTAssertTrue(shown > 120 && shown < 300, "\(shown)")
        swipe(view, [-30], from: 2.05)
        XCTAssertEqual(pager.scrollOffset.x, shown - 30, accuracy: 0.001)
        draw(at: 2.1)
        XCTAssertEqual(pager.scrollOffset.x, shown - 30, accuracy: 0.001, "the page stays under the finger")
        _ = view.pagerWheel(Wheel(-30, .changed, y: 75, time: 2.12))
        draw(at: 3)
        XCTAssertEqual(pager.scrollOffset.x, shown - 60, accuracy: 0.001)
        lift(view, at: 4)
        draw(at: 4)
        draw(at: 5)
        XCTAssertEqual(pager.scrollOffset.x, pager.pagerRest)
        XCTAssertEqual(pager.pagerOffset, 0)
    }

    func testOnlyAnOpenRowThatKeepsAnEdgeStopsThePager() throws {
        for (edge, page) in [("", 1), (", edge: 40", 0)] {
            let (view, row) = try show("""
            state page = 0
            Pager(selection: $page) {
                VStack(spacing: 0) {
                    Rect().frame(width: 300, height: 50).id("row").reveal(trailing: [["id": "pin", "title": "Pin"]]\(edge)) {}
                    Rect().frame(width: 300, height: 50)
                }
                Rect()
            }.frame(width: 300, height: 100).id("pager")
            """, id: "row")
            let screen = try XCTUnwrap(view.surface as? Screen)
            let swipes = screen.painter.swipes
            swipes.isInverted = { true }
            XCTAssertTrue(swipes.begin(row, by: -80), edge)
            swipes.lift()
            XCTAssertEqual(screen.swipedRow?.isOpen, true, edge)
            XCTAssertTrue(view.ownsHorizontalSwipe(atWindowPoint: CGPoint(x: 150, y: 75)) { _ in 0 }, "an open row keeps the swipe of the screen")
            swipe(view, [60, 60], from: 2)
            lift(view, at: 3)
            XCTAssertEqual(view.runtime.value(of: "page"), .int(page), edge)
            view.removeFromSuperview()
        }
    }
}
#endif
