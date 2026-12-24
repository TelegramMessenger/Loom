import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class PictureDrawingTests: XCTestCase {
    func testPixelsAreCountedAtTheScaleAndNeverReachZero() {
        let drawing = LoomPictureDrawing(size: CGSize(width: 10.4, height: 0), scale: 2)
        XCTAssertEqual(drawing.pixelWidth, 20)
        XCTAssertEqual(drawing.pixelHeight, 2)
        XCTAssertEqual(LoomPictureDrawing(size: CGSize(width: 4, height: 4), scale: 0).scale, 1)
    }

    func testAStepKeepsTheTransformItWasAddedWith() {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fill(drawing.bounds)
        drawing.mirror(horizontally: true)
        drawing.fillEllipse(drawing.bounds)
        XCTAssertEqual(drawing.steps.map(\.transform.a), [1, -1])
        XCTAssertEqual(CGPoint(x: 0, y: 3).applying(drawing.transform), CGPoint(x: 20, y: 3))
        drawing.mirror(vertically: true, about: CGPoint(x: 0, y: 4))
        XCTAssertEqual(CGPoint(x: 0, y: 3).applying(drawing.transform), CGPoint(x: 20, y: 5))
    }

    func testATurnedGradientLeavesTheTransformAsItWas() {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fillGradient([], in: drawing.bounds, degrees: 180)
        XCTAssertTrue(drawing.transform == .identity)
        guard case let .gradient(_, start, end) = drawing.steps[0].content else { return XCTFail() }
        let from = start.applying(drawing.steps[0].transform), to = end.applying(drawing.steps[0].transform)
        XCTAssertEqual(from.y, 10, accuracy: 0.001)
        XCTAssertEqual(to.y, 0, accuracy: 0.001)
    }

    func testAMaskAppliesToTheStepsAfterIt() throws {
        #if canImport(CoreGraphics)
        let image = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        #else
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        #endif
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fill(drawing.bounds)
        drawing.isolated { drawing in
            drawing.clip(to: drawing.bounds, mask: image, quality: .medium)
            drawing.fill(drawing.bounds)
            drawing.draw(image, in: drawing.bounds, blend: .softLight, opacity: 0.5)
        }
        drawing.fill(drawing.bounds)
        XCTAssertNil(drawing.steps[0].mask)
        XCTAssertEqual(drawing.steps[1].mask, drawing.steps[2].mask)
        XCTAssertEqual(drawing.steps[2].mask?.quality, .medium)
        XCTAssertEqual(drawing.steps[2].opacity, 0.5)
        XCTAssertNil(drawing.steps[3].mask)
    }
}
