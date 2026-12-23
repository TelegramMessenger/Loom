#if LOOM_PORTABLE
import Foundation
import LoomCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension LoomPixelGrid {
    #if canImport(CoreGraphics)
    init?(_ image: LoomPixelImage) {
        guard let context = Self.context(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: image.pixelSize))
        guard let data = context.makeImage()?.dataProvider?.data as Data? else { return nil }
        self.init(width: image.width, height: image.height, bytesPerRow: image.width * 4, pixels: [UInt8](data))
    }

    private static let layout = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    private static func context(width: Int, height: Int, bytesPerRow: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: LoomRasterSpace.sRGB, bitmapInfo: layout)
    }

    var image: LoomPixelImage? {
        guard pixels.count >= bytesPerRow * height, let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: LoomRasterSpace.sRGB,
                       bitmapInfo: CGBitmapInfo(rawValue: Self.layout), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    #else
    init?(_ image: LoomPixelImage) {
        self.init(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: image.pixels)
    }

    var image: LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels) }
    #endif
}
#endif
