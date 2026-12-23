import XCTest
@testable import LoomUI

final class ModalContainerLayoutTests: XCTestCase {
    func testTheBorderIsDrawnAroundTheContent() {
        XCTAssertEqual(ModalContainerLayout.contentSize(CGSize(width: -5, height: 80)), CGSize(width: 2, height: 80))
        XCTAssertEqual(ModalContainerLayout.contentSize(CGSize(width: 90, height: 1.5)), CGSize(width: 90, height: 2))
        let content = CGSize(width: 300, height: 200)
        XCTAssertEqual(ModalContainerLayout.containerSize(content, bordered: false), content)
        XCTAssertEqual(ModalContainerLayout.containerSize(content, bordered: true), CGSize(width: 302, height: 202))
        for bordered in [false, true] {
            let container = CGRect(origin: CGPoint(x: 40, y: 30), size: ModalContainerLayout.containerSize(content, bordered: bordered))
            let layout = ModalContainerLayout(container: container, bordered: bordered, footerHeight: 0)
            XCTAssertEqual(layout.container, container)
            XCTAssertEqual(layout.clip, CGRect(origin: bordered ? CGPoint(x: 1, y: 1) : .zero, size: content))
            XCTAssertEqual(layout.content, CGRect(origin: .zero, size: content))
            XCTAssertEqual(layout.footer, CGRect(x: 0, y: 200, width: 300, height: 0))
        }
    }

    func testTheFooterStaysAtTheBottomOfTheClip() {
        let container = CGRect(x: 0, y: 40, width: 322, height: 202)
        let layout = ModalContainerLayout(container: container, bordered: true, footerHeight: 48)
        XCTAssertEqual(layout.footer, CGRect(x: 0, y: 152, width: 320, height: 48))
        XCTAssertEqual(ModalContainerLayout.footer(48, in: CGSize(width: 90, height: 30)), CGRect(x: 0, y: 0, width: 90, height: 30))
    }

    func testCentringRoundsToWholePointsAndMayStartOutsideTheWindow() {
        let window = CGSize(width: 501, height: 340)
        XCTAssertEqual(ModalContainerLayout.centered(CGSize(width: 120, height: 61), in: window), CGRect(x: 191, y: 140, width: 120, height: 61))
        XCTAssertEqual(ModalContainerLayout.centered(CGSize(width: 520, height: 341), in: window), CGRect(x: -10, y: -1, width: 520, height: 341))
    }

    func testSheetsKeepToTheirEdgeAndInsideTheWindow() {
        let window = CGSize(width: 320, height: 240)
        func sheet(_ width: CGFloat, _ height: CGFloat, _ edge: String) -> CGRect {
            ModalContainerLayout.sheet(CGSize(width: width, height: height), in: window, edge: edge)
        }
        XCTAssertEqual(sheet(400, 200, "bottom"), CGRect(x: 0, y: 40, width: 320, height: 200))
        XCTAssertEqual(sheet(241, 120, "top"), CGRect(x: 40, y: 0, width: 241, height: 120))
        XCTAssertEqual(sheet(200, 101, "center"), CGRect(x: 60, y: 70, width: 200, height: 101))
        XCTAssertEqual(sheet(200, 500, "top"), CGRect(x: 60, y: 0, width: 200, height: 240))
    }
}
