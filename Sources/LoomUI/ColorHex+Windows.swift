#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

enum LoomHexSpace {
    case sRGB
    case deviceRGB
}

extension LoomColor {
    func loomHex(in space: LoomHexSpace, uppercase: Bool = true) -> String? {
        guard let components = cgColor.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components, components.count >= 3 else { return nil }
        let rgb = loomFormatRGBHex(red: components[0], green: components[1], blue: components[2], uppercase: uppercase)
        let a = loomColorByte(components.count > 3 ? components[3] : 1)
        let digits = uppercase ? loomHexUpperDigits : loomHexLowerDigits
        return rgb + String(decoding: [digits[a >> 4], digits[a & 15]], as: UTF8.self)
    }
}
#endif
