import Foundation
import LoomCore
import LoomGeometry
import XCTest

final class SectionPagesAndOverlayFrameTests: XCTestCase {
    func testSectionPagesWheelTrackSettleAndRTLEdgeCases() {
        var pages = LoomSectionPages(count: 3, selected: 1)
        pages.attach(1, parked: false)
        XCTAssertEqual(pages.position(width: 0), 1)
        XCTAssertEqual(pages.neighbor(towards: 1), 0)
        XCTAssertEqual(pages.neighbor(towards: -1), 2)

        XCTAssertEqual(pages.track(-40, width: 200), 2)
        pages.attach(2, parked: true)
        XCTAssertEqual(pages.placement(of: 2), .parked)
        XCTAssertNil(pages.track(-80, width: 200))
        XCTAssertEqual(pages.placement(of: 2), .page)
        XCTAssertEqual(pages.target(width: 200, velocity: 0), 2)
        XCTAssertEqual(pages.target(width: 200, velocity: 400), 1)

        pages.catchSettle(at: 30, rightToLeft: true)
        XCTAssertEqual(pages.offset, -30)
        XCTAssertEqual(pages.frame(of: 1, size: CGSize(width: 200, height: 100), rightToLeft: true).minX, 30)

        let gen = pages.beginSettle()
        pages.restart(count: 2, selected: 5)
        XCTAssertEqual(pages.generation, gen)
        XCTAssertEqual(pages.selected, 1)
    }

    func testOverlayFrameSpanAndScreenClampingEdgeCases() {
        let left = CGRect(x: 0, y: 0, width: 800, height: 600)
        let right = CGRect(x: 800, y: 0, width: 800, height: 600)
        let nearEdge = CGRect(x: 10, y: 10, width: 40, height: 40)
        let farRight = CGRect(x: 900, y: 20, width: 60, height: 40)

        XCTAssertTrue(LoomOverlayFrame.span([]).isNull)
        XCTAssertNil(LoomOverlayFrame.screen(holding: [nearEdge, farRight], of: [left, right]))
        XCTAssertEqual(LoomOverlayFrame.onScreen(spanning: [nearEdge], margin: 30, screens: [left, right]), CGRect(x: 0, y: 0, width: 80, height: 80))
        XCTAssertNil(LoomOverlayFrame.onScreen(spanning: [nearEdge], margin: -25, screens: [left]))
    }
}
