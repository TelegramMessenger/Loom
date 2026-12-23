import AppKit
import LoomCore
import XCTest
@testable import LoomUI

final class WallpaperPatternLayerTests: XCTestCase {
    private final class Source: LoomImageSource {
        var loads: [CGSize] = []

        func handles(_ name: String) -> Bool { true }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads.append(CGSize(width: size.width * scale, height: size.height * scale))
            update(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage(), false)
            return nil
        }
    }

    func testAPatternIsLoadedAgainForASharperScreenOrABiggerSize() {
        let layer = LoomWallpaperLayer(), source = Source()
        func width(_ size: CGSize, _ scale: CGFloat) -> Int? { layer.sourcePattern("dots", source: source, size: size, scale: scale)?.width }
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 1), 100)
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 2), 200)
        XCTAssertEqual(width(CGSize(width: 300, height: 60), 2), 600)
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 2), 600)
        XCTAssertEqual(source.loads, [CGSize(width: 100, height: 60), CGSize(width: 200, height: 120), CGSize(width: 600, height: 120)])
    }

    func testADarkPatternWithoutPixelsStaysBlack() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        drawBg(.background(image: LoomImage(size: CGSize(width: 4, height: 4)), intensity: 50, colors: [CGColor.white], rotation: nil), isDark: true, bubbled: true, rect: NSRect(x: 0, y: 0, width: 4, height: 4), in: context)
        let bytes = try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
        XCTAssertEqual(Array(bytes.prefix(4)), [0, 0, 0, 255])
    }
}
