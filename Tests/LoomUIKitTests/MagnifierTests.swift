#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class MagnifierTests: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 300))

    override func tearDown() {
        window.endEditing(true)
        window.isHidden = true
        super.tearDown()
    }

    private func magnifier() -> LoomMagnifyView {
        let view = LoomMagnifyView(UIView(), contentSize: CGSize(width: 300, height: 300))
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        return view
    }

    private func pinch(_ view: LoomMagnifyView, _ pinch: ScriptedPinch, scale: CGFloat, _ state: UIGestureRecognizer.State) {
        pinch.scripted = state
        pinch.scale = scale
        view.handlePinch(pinch)
    }

    private func pan(_ view: LoomMagnifyView, _ pan: ScriptedPan, travel: CGPoint, _ state: UIGestureRecognizer.State) {
        pan.scripted = state
        pan.travel = travel
        view.handlePan(pan)
    }

    func testPinchScalesTheCurrentMagnification() throws {
        let view = magnifier()
        let gesture = ScriptedPinch()
        gesture.point = CGPoint(x: 150, y: 150)
        pinch(view, gesture, scale: 2, .began)
        XCTAssertEqual(view.magnify, 2, accuracy: 0.0001)
        pinch(view, gesture, scale: 1.5, .changed)
        XCTAssertEqual(view.magnify, 3, accuracy: 0.0001)
        pinch(view, gesture, scale: 0.5, .changed)
        XCTAssertEqual(view.magnify, 1.5, accuracy: 0.0001)
        pinch(view, gesture, scale: 1, .ended)
        XCTAssertEqual(view.magnify, 1.5, accuracy: 0.0001)
    }

    func testAPanMovesTheContentFromWhereTheTouchWentDown() throws {
        let view = magnifier()
        view.add(magnify: 1, for: CGPoint(x: 150, y: 150))
        let origin = view.contentView.frame.origin
        XCTAssertEqual(origin, CGPoint(x: -150, y: -150))
        let gesture = ScriptedPan()
        gesture.start = CGPoint(x: 100, y: 100)
        pan(view, gesture, travel: CGPoint(x: 12, y: 10), .began)
        pan(view, gesture, travel: CGPoint(x: 40, y: 30), .changed)
        XCTAssertEqual(view.contentView.frame.origin, CGPoint(x: origin.x + 40, y: origin.y + 30))
        pan(view, gesture, travel: CGPoint(x: 40, y: 30), .ended)
        XCTAssertEqual(view.contentView.frame.origin, CGPoint(x: origin.x + 40, y: origin.y + 30))
        pan(view, gesture, travel: CGPoint(x: 70, y: 60), .changed)
        XCTAssertEqual(view.contentView.frame.origin, CGPoint(x: origin.x + 40, y: origin.y + 30), "a change after the pan ended does not move the content")
    }
}
#endif
