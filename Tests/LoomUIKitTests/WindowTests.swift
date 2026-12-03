#if os(iOS)
import LoomPlatform
import XCTest

final class WindowTests: XCTestCase {
    private final class Responder: UIView {
        override var canBecomeFirstResponder: Bool { true }
    }

    private var windows: [UIWindow] = []

    override func tearDown() {
        for window in windows {
            window.endEditing(true)
            window.isHidden = true
        }
        windows = []
        super.tearDown()
    }

    private func window(key: Bool) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        if key { window.makeKeyAndVisible() } else { window.isHidden = false }
        windows.append(window)
        return window
    }

    private func nestedResponder(in window: UIWindow) -> Responder {
        let container = UIView(frame: window.bounds)
        container.addSubview(UIView(frame: container.bounds))
        let responder = Responder(frame: container.bounds)
        container.addSubview(responder)
        window.addSubview(container)
        return responder
    }

    func testAWindowWithoutAFirstResponderReportsNone() {
        XCTAssertNil(window(key: false).firstResponder)
        XCTAssertNil(window(key: true).firstResponder)
    }

    func testAnInactiveWindowFindsItsNestedFirstResponder() {
        let inactive = window(key: false)
        let responder = nestedResponder(in: inactive)
        XCTAssertTrue(responder.becomeFirstResponder())
        XCTAssertFalse(inactive.isKeyWindow)
        XCTAssertTrue(inactive.firstResponder === responder)
    }

    func testTheKeyWindowFindsItsNestedFirstResponder() {
        let key = window(key: true)
        XCTAssertTrue(key.isKeyWindow)
        let responder = nestedResponder(in: key)
        XCTAssertTrue(responder.becomeFirstResponder())
        XCTAssertTrue(key.firstResponder === responder)
    }

    func testAFirstResponderInAnotherWindowIsNotReported() {
        let key = window(key: true)
        let other = window(key: false)
        let responder = nestedResponder(in: other)
        XCTAssertTrue(responder.becomeFirstResponder())
        XCTAssertNil(key.firstResponder)
        XCTAssertTrue(other.firstResponder === responder)
    }
}
#endif
