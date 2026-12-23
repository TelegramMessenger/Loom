import XCTest
@testable import LoomCore
@testable import LoomUI

final class GlassSpecParkingPolicyTests: XCTestCase {
    func testScrollAndParkingThresholds() {
        typealias Policy = LoomHostedGlassParkingPolicy
        let scroll = Element(node: 0, kind: .scroll, scope: .empty)
        let child = Element(node: 1, kind: .vstack, scope: .empty)
        scroll.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        child.frame = CGRect(x: 0, y: 130, width: 10, height: 10)
        XCTAssertNil(Policy.hostedGlassNear(child, margin: 0))
        child.parent = scroll
        XCTAssertEqual(Policy.hostedGlassNear(child, margin: 10), false)
        XCTAssertTrue(Policy.parksHostedGlass(frame: child.frame, visible: scroll.frame, hosted: false, keep: 40, attach: 10))
        XCTAssertFalse(Policy.parksHostedGlass(frame: child.frame, visible: scroll.frame, hosted: true, keep: 40, attach: 10))
        var offsets = [ObjectIdentifier: CGPoint]()
        var travel: CGFloat = 0
        Policy.noteHostedGlassScroll(scroll, scrolls: &offsets, travel: &travel)
        XCTAssertEqual(travel, .greatestFiniteMagnitude)
        travel = 0
        scroll.scrollOffset = CGPoint(x: -5, y: 35)
        Policy.noteHostedGlassScroll(scroll, scrolls: &offsets, travel: &travel)
        XCTAssertEqual(travel, 40)
        XCTAssertEqual(Policy.hostedGlassNear(child, margin: 0), true)
        XCTAssertTrue(Policy.shouldUpdate(visible: scroll.frame, lastChecked: scroll.frame, travel: travel, step: 40))
        XCTAssertFalse(Policy.shouldUpdate(visible: scroll.frame, lastChecked: scroll.frame, travel: 39, step: 40))
        XCTAssertFalse(Policy.shouldRecycle(poolCount: 16))
    }
}
