#if os(iOS)
import LoomNavigation
import LoomPlatform
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NavigationTests: XCTestCase {
    private final class ScriptedPan: UIPanGestureRecognizer {
        var start = CGPoint.zero
        var travel = CGPoint.zero
        var speed = CGPoint.zero
        var scripted = UIGestureRecognizer.State.possible

        override var state: UIGestureRecognizer.State {
            get { scripted }
            set { scripted = newValue }
        }

        override func location(in view: UIView?) -> CGPoint { CGPoint(x: start.x + travel.x, y: start.y + travel.y) }
        override func translation(in view: UIView?) -> CGPoint { travel }
        override func velocity(in view: UIView?) -> CGPoint { speed }
    }

    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))

    private func page(_ color: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("Rect().fillWidth().fillHeight().background(\"\(color)\")").encoded())
        return LoomView(document: doc, theme: LoomTheme.light, frame: window.bounds)
    }

    private func stack() throws -> (LoomNavigationView, LoomView, LoomView) {
        let root = try page("#ff0000")
        let next = try page("#0000ff")
        let nav = LoomNavigationView(frame: window.bounds, root: root)
        window.addSubview(nav)
        window.isHidden = false
        nav.push(next, animated: false)
        return (nav, root, next)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func scriptedPan(on nav: LoomNavigationView) throws -> ScriptedPan {
        let installed = try XCTUnwrap(nav.monitor as? UIPanGestureRecognizer)
        XCTAssertTrue(installed.view === nav)
        nav.removeSwipeMonitor()
        let pan = ScriptedPan()
        nav.addGestureRecognizer(pan)
        nav.monitor = pan
        return pan
    }

    private func begins(_ nav: LoomNavigationView, _ pan: ScriptedPan, from start: CGPoint, travel: CGPoint, speed: CGPoint) -> Bool {
        pan.start = start
        pan.travel = travel
        pan.speed = speed
        return nav.gestureRecognizerShouldBegin(pan)
    }

    func testPushAndPopChangeTheVisiblePage() throws {
        let (nav, root, next) = try stack()
        var popped: [UIView] = []
        nav.onPopped = { popped.append($0) }
        XCTAssertTrue(nav.top === next)
        XCTAssertEqual(nav.pages.count, 2)
        XCTAssertTrue(next.window === window)
        XCTAssertNil(root.window)
        XCTAssertEqual(next.superview?.convert(next.frame, to: nav), nav.bounds)
        XCTAssertTrue(nav.pop(animated: false) === next)
        XCTAssertTrue(nav.top === root)
        XCTAssertTrue(root.window === window)
        XCTAssertNil(next.window)
        XCTAssertTrue(popped.first === next)
        XCTAssertNil(nav.pop(animated: false))
    }

    func testAnimatedPushAndPopSettle() throws {
        let root = try page("#ff0000")
        let next = try page("#0000ff")
        let nav = LoomNavigationView(frame: window.bounds, root: root)
        window.addSubview(nav)
        window.isHidden = false
        var tops: [UIView] = []
        var popped: [UIView] = []
        nav.onTopChange = { tops.append($0) }
        nav.onPopped = { popped.append($0) }
        nav.push(next)
        XCTAssertTrue(tops.last === next)
        waitUntil { root.window == nil }
        XCTAssertEqual(next.superview?.convert(next.bounds, to: nav), nav.bounds)
        nav.pop()
        XCTAssertTrue(tops.last === root)
        waitUntil { popped.first === next }
        XCTAssertNil(next.window)
        XCTAssertEqual(root.superview?.convert(root.bounds, to: nav), nav.bounds)
    }

    func testTheBackSwipeBeginsOnlyFromTheLeadingEdge() throws {
        let (nav, _, _) = try stack()
        let pan = try scriptedPan(on: nav)
        let rightward = CGPoint(x: 400, y: 20)
        XCTAssertTrue(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        XCTAssertTrue(begins(nav, pan, from: CGPoint(x: 24, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 25, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 120, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: 1, y: 8), speed: CGPoint(x: 20, y: 400)))
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: -8, y: 1), speed: CGPoint(x: -400, y: 0)))
        var asked: [CGPoint] = []
        nav.shouldBeginSwipe = { asked.append($0); return false }
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        XCTAssertEqual(asked, [CGPoint(x: 18, y: 201)])
        nav.shouldBeginSwipe = nil
        nav.interactivePop = false
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
        nav.interactivePop = true
        nav.pop(animated: false)
        XCTAssertFalse(begins(nav, pan, from: CGPoint(x: 10, y: 200), travel: CGPoint(x: 8, y: 1), speed: rightward))
    }

    func testAnotherPanIsLeftToTheView() throws {
        let (nav, _, _) = try stack()
        let other = ScriptedPan()
        other.start = CGPoint(x: 200, y: 200)
        other.speed = CGPoint(x: 400, y: 0)
        nav.addGestureRecognizer(other)
        XCTAssertTrue(nav.gestureRecognizerShouldBegin(other))
    }

    func testTheSwipeGestureDrivesAnInteractivePop() throws {
        let (nav, root, next) = try stack()
        let pan = try scriptedPan(on: nav)
        var popped: [UIView] = []
        nav.onPopped = { popped.append($0) }
        let handler = NSSelectorFromString("handleSwipePan:")
        XCTAssertTrue(nav.responds(to: handler))
        pan.start = CGPoint(x: 5, y: 200)
        pan.state = .began
        nav.perform(handler, with: pan)
        XCTAssertNotNil(nav.swipe)
        XCTAssertTrue(root.window === window)
        pan.travel = CGPoint(x: 60, y: 0)
        pan.state = .changed
        nav.perform(handler, with: pan)
        XCTAssertEqual(nav.swipe?.delta, 60)
        XCTAssertEqual(next.superview?.superview?.frame.minX, 60)
        pan.travel = CGPoint(x: 20, y: 0)
        pan.speed = CGPoint(x: 50, y: 0)
        pan.state = .ended
        nav.perform(handler, with: pan)
        XCTAssertNil(nav.swipe)
        XCTAssertTrue(nav.top === next, "a short slow release goes back")
        waitUntil { root.window == nil }

        pan.travel = .zero
        pan.state = .began
        nav.perform(handler, with: pan)
        pan.travel = CGPoint(x: 30, y: 0)
        pan.state = .changed
        nav.perform(handler, with: pan)
        pan.speed = CGPoint(x: 900, y: 0)
        pan.state = .ended
        nav.perform(handler, with: pan)
        XCTAssertTrue(nav.top === root, "a fast flick commits")
        waitUntil { popped.first === next }
    }

    func testTheSharedInteractivePopCommitsPastAQuarter() throws {
        let (nav, root, next) = try stack()
        XCTAssertTrue(nav.beginInteractivePop())
        XCTAssertFalse(nav.beginInteractivePop())
        XCTAssertEqual(nav.updateInteractivePop(delta: 500), nav.bounds.width)
        XCTAssertEqual(nav.updateInteractivePop(delta: 100), 100)
        nav.endInteractivePop()
        XCTAssertTrue(nav.top === root)
        waitUntil { next.window == nil }
        XCTAssertFalse(nav.beginInteractivePop())
    }

    func testTheNavigationControllerRestoresFocusPerScreen() throws {
        final class Screen {}
        let first = Screen()
        let second = Screen()
        let controller = LoomNavigationController(root: first)
        controller.push(second)
        XCTAssertEqual(controller.screens.count, 2)
        let page = UIView(frame: window.bounds)
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 30))
        page.addSubview(field)
        window.addSubview(page)
        window.makeKeyAndVisible()
        XCTAssertTrue(field.becomeFirstResponder())
        controller.rememberFocus(for: first, in: page, window: window)
        XCTAssertTrue(field.resignFirstResponder())
        XCTAssertTrue(controller.restoreFocus(for: first, in: page, window: window))
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertFalse(controller.restoreFocus(for: first, in: page, window: window))
        controller.rememberFocus(for: second, in: page, window: window)
        XCTAssertTrue(controller.pop() === second)
        XCTAssertFalse(controller.restoreFocus(for: second, in: page, window: window))
        XCTAssertNil(controller.pop())
    }
}
#endif
