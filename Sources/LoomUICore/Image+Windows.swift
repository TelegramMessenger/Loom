#if os(Windows)
import Foundation
import LoomGraphics
import WinSDK

extension LoomCoreImage {
    private static let joinsApartment: Bool = {
        var usage: CO_MTA_USAGE_COOKIE?
        return CoIncrementMTAUsage(&usage) >= 0
    }()

    public convenience init?(encoded data: Data) {
        guard Self.joinsApartment, let decoded = try? ImageCodec.decode([UInt8](data)), let pixels = try? decoded.pixels(),
              let provider = LoomDataProvider(data: Data(pixels)), let space = LoomColorSpace(name: LoomColorSpace.sRGB) else { return nil }
        let width = Int(decoded.width)
        let info = LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedFirst.rawValue | LoomBitmapInfo.byteOrder32Little.rawValue)
        self.init(width: width, height: Int(decoded.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
