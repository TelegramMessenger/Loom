import XCTest
import LoomCore
@testable import LoomUI

final class GlassPressHierarchyTests: XCTestCase {
    func testUnpressedFrameReversesScaleAndTranslation() {
        let pressed = CGRect(x: 112, y: 54, width: 110, height: 44)
        let restored = LoomGlassPressGeometry.unpressedFrame(pressed, center: CGPoint(x: 100, y: 50), translation: CGPoint(x: 10, y: 2), scaleX: 1.1, scaleY: 1.1)
        XCTAssertEqual(restored.minX, 101.818, accuracy: 0.01)
        XCTAssertEqual(restored.minY, 51.818, accuracy: 0.01)
        XCTAssertEqual(restored.width, 100, accuracy: 0.01)
        XCTAssertEqual(restored.height, 40, accuracy: 0.01)
    }

    func testUnpressedFrameReturnsInputForZeroScale() {
        let frame = CGRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(LoomGlassPressGeometry.unpressedFrame(frame, center: .zero, translation: .zero, scaleX: 0, scaleY: 1), frame)
        XCTAssertEqual(LoomGlassPressGeometry.unpressedFrame(frame, center: .zero, translation: .zero, scaleX: 1, scaleY: 0), frame)
    }
}
