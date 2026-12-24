import LoomCore
@testable import LoomUI
import XCTest

final class BitmapImageTests: XCTestCase {
    func testPixelsBecomeAnImageOnlyWhenTheyCoverIt() throws {
        let rowBytes = LoomBitmap.rowBytes(3)
        XCTAssertEqual(rowBytes, 64)
        let image = try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 7, count: rowBytes * 2), width: 3, height: 2, bytesPerRow: rowBytes, space: LoomRasterSpace.sRGB))
        XCTAssertEqual([image.width, image.height, image.bytesPerRow], [3, 2, rowBytes])
        XCTAssertNil(LoomBitmap.image([UInt8](repeating: 7, count: rowBytes), width: 3, height: 2, bytesPerRow: rowBytes, space: LoomRasterSpace.sRGB))
        XCTAssertNil(LoomBitmap.image([], width: 0, height: 0, bytesPerRow: 0, space: LoomRasterSpace.sRGB))
    }

    func testPixelsOfAPictureAreReadInRGBAOrder() throws {
        let rowBytes = LoomBitmap.rowBytes(1)
        var bytes = [UInt8](repeating: 0, count: rowBytes)
        bytes.replaceSubrange(0 ..< 4, with: [10, 20, 30, 255])
        let source = try XCTUnwrap(LoomBitmap.image(bytes, width: 1, height: 1, bytesPerRow: rowBytes, space: LoomRasterSpace.sRGB))
        let pixels = try XCTUnwrap(LoomImage(source, size: CGSize(width: 0.5, height: 0.5)).pixels)
        XCTAssertEqual([UInt8](pixels.premultipliedRGBA), [30, 20, 10, 255])
        XCTAssertEqual(pixels.scale, 2)
    }
}
