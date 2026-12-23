import LoomGeometry
@testable import LoomUI
import XCTest

final class OverlayFrameTests: XCTestCase {
    private let left = CGRect(x: 0, y: 0, width: 1000, height: 800), right = CGRect(x: 1000, y: 0, width: 1000, height: 800)

    func testTheFirstScreenWithEveryCentreIsChosen() {
        let near = CGRect(x: 100, y: 100, width: 50, height: 50), across = CGRect(x: 900, y: 100, width: 180, height: 50), far = CGRect(x: 1500, y: 100, width: 50, height: 50)
        XCTAssertEqual(OverlayFrame.screen(holding: [near, across], of: [right, left]), left)
        XCTAssertEqual(OverlayFrame.screen(holding: [far], of: [left, right]), right)
        XCTAssertNil(OverlayFrame.screen(holding: [near, far], of: [left, right]))
        XCTAssertNil(OverlayFrame.screen(holding: [], of: [left, right]))
        XCTAssertNil(OverlayFrame.screen(holding: [near], of: []))
    }

    func testTheFrameCoversEveryRectangleWithItsMarginInsideTheScreen() {
        let first = CGRect(x: 40, y: 300, width: 60, height: 60), second = CGRect(x: 400, y: 100, width: 200, height: 100)
        XCTAssertEqual(OverlayFrame.span([first, second]), CGRect(x: 40, y: 100, width: 560, height: 260))
        XCTAssertTrue(OverlayFrame.span([]).isNull)
        XCTAssertEqual(OverlayFrame.onScreen(spanning: [first, second], margin: 0, screens: [left]), CGRect(x: 40, y: 100, width: 560, height: 260))
        XCTAssertEqual(OverlayFrame.onScreen(spanning: [first, second], margin: 50, screens: [left]), CGRect(x: 0, y: 50, width: 650, height: 360))
        XCTAssertNil(OverlayFrame.onScreen(spanning: [first], margin: -30, screens: [left]))
        XCTAssertNil(OverlayFrame.onScreen(spanning: [first], margin: 0, screens: [right]))
    }

    func testAPivotSitsOnAWholePixelAndStaysPutWhileScaling() {
        let pivot = PixelPivot(size: CGSize(width: 101, height: 33.5), scale: 2)
        XCTAssertEqual(pivot.point, CGPoint(x: 50.5, y: 16.5))
        XCTAssertEqual(PixelPivot(size: CGSize(width: 101, height: 33.5), scale: 1).point, CGPoint(x: 50, y: 16))
        let grown = pivot.scaled(1.5)
        func map(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * grown.m11 + grown.m41, y: p.y * grown.m22 + grown.m42) }
        XCTAssertEqual(map(pivot.point), pivot.point)
        XCTAssertEqual(map(CGPoint(x: 60.5, y: 16.5)), CGPoint(x: 65.5, y: 16.5))
        XCTAssertEqual(grown.m33, 1)
        XCTAssertTrue(pivot.scaled(1).isIdentity)
    }
}
