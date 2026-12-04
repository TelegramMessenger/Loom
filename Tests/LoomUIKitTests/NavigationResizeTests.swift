#if os(iOS)
import LoomNavigation
import LoomPlatform
import XCTest

final class NavigationResizeTests: XCTestCase {
    func testAResizedScrollingPageScrollsDuringItsSizeAnimation() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        window.isHidden = false
        defer { window.isHidden = true }
        let stage = LoomNavigationStage(frame: window.bounds)
        window.addSubview(stage)
        let page = UIScrollView(frame: CGRect(x: 0, y: 40, width: 300, height: 360))
        page.contentInsetAdjustmentBehavior = .never
        page.contentSize = CGSize(width: 300, height: 2000)
        page.contentOffset = CGPoint(x: 0, y: 100)
        stage.addSubview(page)
        CATransaction.flush()
        stage.setPageFrame(CGRect(x: 0, y: 80, width: 300, height: 320), for: page, animated: true)
        page.contentOffset = CGPoint(x: 0, y: 300)
        CATransaction.flush()
        let size = try XCTUnwrap(page.layer.animation(forKey: "loom.header.bounds") as? CABasicAnimation)
        XCTAssertEqual(size.keyPath, "bounds.size")
        XCTAssertEqual(size.fromValue as? NSValue, NSValue(cgSize: CGSize(width: 300, height: 360)))
        XCTAssertEqual(size.toValue as? NSValue, NSValue(cgSize: CGSize(width: 300, height: 320)))
        let position = try XCTUnwrap(page.layer.animation(forKey: "loom.header.position") as? CABasicAnimation)
        XCTAssertEqual(position.keyPath, "position.y")
        XCTAssertEqual(page.frame, CGRect(x: 0, y: 80, width: 300, height: 320))
        XCTAssertEqual(page.bounds.origin, CGPoint(x: 0, y: 300))
        XCTAssertEqual(try XCTUnwrap(page.layer.presentation()).bounds.origin, CGPoint(x: 0, y: 300))
    }
}
#endif
