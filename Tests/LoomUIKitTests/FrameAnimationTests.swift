#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

private final class ScrollControl: LoomNativeControl {
    let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    var view: LoomPlatformView { scroll }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class FrameAnimationTests: XCTestCase {
    private var window: UIWindow!
    private var control: ScrollControl!

    override func setUp() {
        super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        window.isHidden = false
        control = ScrollControl()
        control.scroll.contentSize = CGSize(width: 100, height: 2000)
        window.addSubview(control.scroll)
        CATransaction.flush()
    }

    override func tearDown() {
        window.isHidden = true
        window = nil
        control = nil
        super.tearDown()
    }

    private func assertOnlyPositionAndSizeAnimate(file: StaticString = #filePath, line: UInt = #line) throws {
        let layer = control.scroll.layer
        CATransaction.flush()
        XCTAssertEqual(Set(layer.animationKeys() ?? []), ["position", "bounds.size"], file: file, line: line)
        let size = try XCTUnwrap(layer.animation(forKey: "bounds.size") as? CABasicAnimation, file: file, line: line)
        XCTAssertEqual(size.keyPath, "bounds.size", file: file, line: line)
        XCTAssertEqual(size.fromValue as? NSValue, NSValue(cgSize: CGSize(width: 100, height: 100)), file: file, line: line)
        XCTAssertEqual(size.toValue as? NSValue, NSValue(cgSize: CGSize(width: 100, height: 200)), file: file, line: line)
    }

    func testATimedFrameAnimationLeavesTheScrollOffsetUnanimated() throws {
        control.scroll.animateFrame(to: CGRect(x: 0, y: 50, width: 100, height: 200), duration: 10)
        try assertOnlyPositionAndSizeAnimate()
    }

    func testASpringNativeMoveLeavesTheScrollOffsetUnanimated() throws {
        LoomNativeMotion.move(control, to: CGRect(x: 0, y: 50, width: 100, height: 200), curve: LoomCurve(kind: .spring(mass: 1, stiffness: 1, damping: 1), duration: 10, delay: 0))
        try assertOnlyPositionAndSizeAnimate()
    }
}
#endif
