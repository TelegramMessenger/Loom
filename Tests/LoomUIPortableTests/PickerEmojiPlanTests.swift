import LoomGeometry
import XCTest
@testable import LoomUI

final class PickerEmojiPlanTests: XCTestCase {
    func testOnlyKnownGlyphsAtTheOriginAreDrawnDirectly() {
        let origin = CGPoint.zero
        XCTAssertTrue(PickerEmojiPlan.accepts(glyphs: [136, 3843], positions: [origin, origin]))
        XCTAssertFalse(PickerEmojiPlan.accepts(glyphs: [135], positions: [origin]))
        XCTAssertFalse(PickerEmojiPlan.accepts(glyphs: [200, 3844], positions: [origin, origin]))
        XCTAssertFalse(PickerEmojiPlan.accepts(glyphs: [200, 201], positions: [origin, CGPoint(x: 1, y: 0)]))
    }

    func testTheEmptyEdgeIsTrimmedAtTheTwoScreenScales() throws {
        let plain = try XCTUnwrap(PickerEmojiPlan.trim(scale: 1)), retina = try XCTUnwrap(PickerEmojiPlan.trim(scale: 2))
        XCTAssertEqual([plain.x, plain.y, retina.x, retina.y], [1, 2, 2, 5])
        XCTAssertNil(PickerEmojiPlan.trim(scale: 1.5))
        XCTAssertNil(PickerEmojiPlan.trim(scale: 3))
    }
}
