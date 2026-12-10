import Foundation
import LoomGeometry

package struct LoomHSBColor {
    package var hue: CGFloat
    package var saturation: CGFloat
    package var brightness: CGFloat
    package var alpha: CGFloat

    private static let deviceRGB = LoomCGColorSpaceCreateDeviceRGB()
    private static let sRGB = LoomCGColorSpace(name: LoomCGColorSpace.sRGB) ?? LoomCGColorSpaceCreateDeviceRGB()
    private static let extendedSRGB = LoomCGColorSpace(name: LoomCGColorSpace.extendedSRGB) ?? sRGB

    package static func inDeviceRGB(_ color: LoomCGColor) -> LoomCGColor? {
        guard let converted = color.converted(to: deviceRGB, intent: .defaultIntent, options: nil), converted.numberOfComponents == 4 else { return nil }
        return converted
    }

    package init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
        self.alpha = alpha
    }

    package init?(_ color: LoomCGColor) {
        guard let device = LoomHSBColor.inDeviceRGB(color), let k = device.components else { return nil }
        let r = k[0], g = k[1], b = k[2]
        let high = max(r, g, b), delta = high - min(r, g, b)
        var h: CGFloat = 0
        if delta != 0 {
            if high == r {
                h = (g - b) / delta
            } else if high == g {
                h = 2 + (b - r) / delta
            } else {
                h = 4 + (r - g) / delta
            }
            h /= 6
            if h <= 0 { h += 1 }
        }
        self.init(hue: h, saturation: high == 0 ? 0 : delta / high, brightness: high, alpha: k[3])
    }

    package var color: LoomCGColor {
        let v = brightness, s = saturation
        var r = v, g = v, b = v
        if s != 0 {
            let sector = (hue >= 1 ? 0 : hue) * 6
            let i = sector.rounded(.down), f = sector - i
            let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
            switch Int(i) {
            case 0: (r, g, b) = (v, t, p)
            case 1: (r, g, b) = (q, v, p)
            case 2: (r, g, b) = (p, v, t)
            case 3: (r, g, b) = (p, q, v)
            case 4: (r, g, b) = (t, p, v)
            default: (r, g, b) = (v, p, q)
            }
        }
        let space = max(r, g, b) > 1 ? LoomHSBColor.extendedSRGB : LoomHSBColor.sRGB
        return LoomCGColor(colorSpace: space, components: [r, g, b, alpha]) ?? LoomCGColor(gray: v, alpha: alpha)
    }
}
