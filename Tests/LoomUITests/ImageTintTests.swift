import Cocoa
import XCTest
import LoomUI

final class ImageTintTests: XCTestCase {
    func testTintScalesTheMaskOnlyOnce() throws {
        let context = try XCTUnwrap(LoomRasterSpace.context(width: 32, height: 16))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let icon = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 32, height: 16))
        for zoom: CGFloat in [0.5, 2] {
            let image = icon.precomposed(.red, scale: 1, zoom: zoom)
            let pixels = NSBitmapImageRep(cgImage: image)
            let y = image.height / 2
            XCTAssertGreaterThan(try XCTUnwrap(pixels.colorAt(x: image.width / 4, y: y)).alphaComponent, 0.95)
            XCTAssertLessThan(try XCTUnwrap(pixels.colorAt(x: image.width * 3 / 4, y: y)).alphaComponent, 0.05)
        }
    }

    func testTintCacheRespectsScaleAndFlipping() throws {
        let context = try XCTUnwrap(LoomRasterSpace.context(width: 4, height: 2))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 1))
        let icon = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 4, height: 2))
        let color = NSColor(srgbRed: 0.3, green: 0.2, blue: 0.6, alpha: 0.5)
        let direct = icon.precomposed(color, scale: 1), flipped = icon.precomposed(color, flipVertical: true, scale: 1)
        let pixels = try XCTUnwrap(direct.dataProvider?.data as Data?)
        XCTAssertEqual(flipped.dataProvider?.data as Data?, pixels.suffix(direct.bytesPerRow) + pixels.prefix(direct.bytesPerRow))
        XCTAssertEqual(icon.precomposed(color, scale: 2).width, 8)
        XCTAssertTrue(direct === icon.precomposed(color, scale: 1))
    }
}
