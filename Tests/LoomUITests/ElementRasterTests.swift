import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ElementRasterTests: XCTestCase {
    func testAnElementRendersAloneAtTheRequestedScaleTopDown() throws {
        let view = try rendered("""
        VStack(spacing: 0) {
            Rect().fill("#FF0000").frame(width: 30, height: 10).id("top")
            Rect().fill("#0000FF").frame(width: 30, height: 10).id("bottom")
        }
        """, width: 30, height: 20, trust: .app)
        CATransaction.flush()
        let (image, frame) = try XCTUnwrap(view.renderedImage(ofElement: "bottom", scale: 2))
        XCTAssertEqual(frame, CGRect(x: 0, y: 10, width: 30, height: 10))
        XCTAssertEqual(image.width, 60)
        XCTAssertEqual(image.height, 20)
        let whole = try XCTUnwrap(view.renderedImage(of: view.bounds, scale: 1))
        let rep = NSBitmapImageRep(cgImage: whole)
        XCTAssertEqual(rep.colorAt(x: 15, y: 2)?.redComponent ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(rep.colorAt(x: 15, y: 17)?.blueComponent ?? 0, 1, accuracy: 0.01)
        XCTAssertNil(view.renderedImage(ofElement: "missing", scale: 2))
        XCTAssertNil(view.renderedImage(of: .zero, scale: 2))
    }
}
