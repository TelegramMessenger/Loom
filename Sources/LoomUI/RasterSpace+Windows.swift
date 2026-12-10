#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomRasterSpace {
    static func of(_ window: LoomWindow?) -> LoomCGColorSpace { sRGB }

    static func isChromatic(_ image: LoomCGImage) -> Bool {
        guard image.width * image.height <= 1 << 20, let data = image.premultipliedBGRA() else { return false }
        for i in stride(from: 0, to: data.count, by: 4) {
            let b = Int(data[i]), g = Int(data[i + 1]), r = Int(data[i + 2])
            if max(r, g, b) - min(r, g, b) > 24 { return true }
        }
        return false
    }
}
#endif
