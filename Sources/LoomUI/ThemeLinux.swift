#if !canImport(AppKit)
import Foundation
import LoomCore
import LoomGeometry

enum LoomThemePlatform {
    static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> LoomColor {
        LoomColor.loomSRGB(red: r, green: g, blue: b, alpha: a)
    }

    static func systemColors(dark: Bool) -> [String: LoomColor] {
        if dark {
            return [
                "systemBlue": LoomTheme.rgb(0x0a84ff), "systemTeal": LoomTheme.rgb(0x40c8e0),
                "systemOrange": LoomTheme.rgb(0xff9f0a), "systemYellow": LoomTheme.rgb(0xffd60a),
            ]
        }
        return [
            "systemBlue": LoomTheme.rgb(0x007aff), "systemTeal": LoomTheme.rgb(0x30b0c7),
            "systemOrange": LoomTheme.rgb(0xff9500), "systemYellow": LoomTheme.rgb(0xffcc00),
        ]
    }

    static func srgbComponents(_ c: LoomColor) -> [Double]? {
        [Double(c.red), Double(c.green), Double(c.blue), Double(c.alpha)]
    }

    static func mixedHSB(_ from: [Double], _ to: [Double], _ fraction: Double) -> LoomColor? {
        let a = LoomTheme.hsb(from), b = LoomTheme.hsb(to)
        var hue = b[0] - a[0]
        if hue > 0.5 { hue -= 1 }
        if hue < -0.5 { hue += 1 }
        let mixedHue = (a[0] + hue * fraction + 1).truncatingRemainder(dividingBy: 1)
        let c = LoomTheme.rgb(hue: mixedHue, saturation: a[1] + (b[1] - a[1]) * fraction, brightness: a[2] + (b[2] - a[2]) * fraction)
        let alpha = from[3] + (to[3] - from[3]) * fraction
        return LoomTheme.srgb(CGFloat(c[0]), CGFloat(c[1]), CGFloat(c[2]), CGFloat(alpha))
    }

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        let key = LoomTheme.MixKey(from: from, to: to, fraction: fraction)
        if let known = LoomTheme.mixes[key] { return known }
        let t = CGFloat(fraction)
        let made = LoomTheme.srgb(from.red + (to.red - from.red) * t, from.green + (to.green - from.green) * t, from.blue + (to.blue - from.blue) * t, from.alpha + (to.alpha - from.alpha) * t)
        if LoomTheme.mixes.count > 64 { LoomTheme.mixes.removeAll() }
        LoomTheme.mixes[key] = made
        return made
    }

    static func brightness(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        let parts = LoomTheme.hsb([Double(c.red), Double(c.green), Double(c.blue), Double(c.alpha)])
        let rgb = LoomTheme.rgb(hue: parts[0], saturation: parts[1], brightness: min(1, max(0, parts[2] * Double(amount))))
        return LoomTheme.srgb(CGFloat(rgb[0]), CGFloat(rgb[1]), CGFloat(rgb[2]), c.alpha)
    }

    static func avatar(_ size: FontSize) -> LoomFont {
        LoomFontFamily.rounded.font(size, weight: .bold)
    }

    static func designed(_ design: String, size: CGFloat, weight: LoomFontWeight, italic: Bool) -> LoomFont {
        let base = LoomFont.systemFont(ofSize: size, weight: weight)
        if design == "monospaced" { return LoomFontFamily.styled(.loomMonospaced(ofSize: size, weight: weight), italic: italic) }
        let face = LoomFontFamily.styled(base.designed(design, size: size), italic: italic)
        return italic && !face.isItalic ? LoomFontFamily.styled(base, italic: true) : face
    }

    static func hostFont(size: CGFloat, weight: LoomFontWeight) -> LoomFont? {
        nil
    }
}
#endif
