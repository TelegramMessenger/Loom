#if os(Windows)
import Foundation
import LoomUICore

final class LoomBitmap {
    static let bgra = LoomCGImageAlphaInfo.premultipliedFirst.rawValue | LoomCGBitmapInfo.byteOrder32Little.rawValue
    static let ownedLimit = 32 << 10

    static func rowBytes(_ width: Int, bytesPerPixel: Int = 4) -> Int { width * bytesPerPixel }

    let context: LoomCGContext
    let width: Int
    let height: Int

    init?(width: Int, height: Int, space: LoomCGColorSpace, bitsPerComponent: Int = 8, bitmapInfo: UInt32 = LoomBitmap.bgra) {
        guard width > 0, height > 0 else { return nil }
        context = LoomCGContext(width: width, height: height)
        self.width = width
        self.height = height
    }

    func makeImage() -> LoomCGImage? { context.makeImage() }
}
#endif
