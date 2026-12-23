import LoomCore
import LoomUI
import XCTest

final class PictureRenderingTests: XCTestCase {
    private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    private func pixel(_ image: CGImage?, _ x: Int, _ y: Int) throws -> [UInt8] {
        let image = try XCTUnwrap(image), data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let start = y * image.bytesPerRow + x * 4
        return Array(data[start ..< start + 4])
    }

    private func halfMask() throws -> CGImage {
        var mask = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        mask.fill(CGRect(x: 0, y: 0, width: 5, height: 10))
        return try XCTUnwrap(mask.image())
    }

    func testStepsCoverEachOtherInOrder() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10), scale: 2)
        drawing.fill(drawing.bounds, red)
        drawing.fill(CGRect(x: 0, y: 0, width: 5, height: 10), blue)
        let image = drawing.image()
        XCTAssertEqual(image?.width, 20)
        XCTAssertEqual(try pixel(image, 2, 2), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(image, 18, 2), [0, 0, 255, 255])
    }

    func testAMaskFollowsTheTransformItWasSetWith() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        drawing.fill(drawing.bounds, red)
        drawing.mirror(horizontally: true)
        drawing.clip(to: drawing.bounds, mask: try halfMask())
        drawing.fill(drawing.bounds, blue)
        let image = drawing.image()
        XCTAssertEqual(try pixel(image, 1, 5), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(image, 8, 5), [255, 0, 0, 255])
    }

    func testCuttingAShapeLeavesThePixelsOutsideItsRectangle() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fill(drawing.bounds, red)
        drawing.draw(try halfMask(), in: CGRect(x: 0, y: 0, width: 10, height: 10), blend: .destinationIn)
        let image = drawing.image()
        XCTAssertEqual(try pixel(image, 2, 5), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(image, 7, 5), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(image, 15, 5), [0, 0, 255, 255])
    }

    func testAnOpaquePictureHasNoAlphaAndPixelsCanBeAdjusted() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 4, height: 4), isOpaque: true)
        XCTAssertEqual(drawing.image()?.alphaInfo, .noneSkipFirst)
        drawing = LoomPictureDrawing(size: CGSize(width: 4, height: 4))
        drawing.fill(drawing.bounds, red)
        let image = drawing.image { pixels, width, height, bytesPerRow in
            XCTAssertEqual([width, height, bytesPerRow], [4, 4, 64])
            pixels[2] = 9
        }
        XCTAssertEqual(try pixel(image, 0, 0), [0, 0, 9, 255])
        XCTAssertEqual(try pixel(image, 1, 0), [0, 0, 255, 255])
    }

    func testClearingUnderAMaskCutsItsShape() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        drawing.fill(drawing.bounds, red)
        drawing.clip(to: drawing.bounds, mask: try halfMask())
        drawing.clear(drawing.bounds)
        let image = drawing.image()
        XCTAssertEqual(try pixel(image, 1, 5), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(image, 8, 5), [0, 0, 255, 255])
    }

    func testAPictureKeepsItsQuality() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 4, height: 4))
        XCTAssertEqual(drawing.render()?.isHighQuality, true)
        drawing.isHighQuality = false
        XCTAssertEqual(drawing.render()?.isHighQuality, false)
    }
}
