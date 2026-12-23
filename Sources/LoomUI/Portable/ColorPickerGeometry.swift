import Foundation

public struct LoomHSV: Equatable {
    public var hue: CGFloat
    public var saturation: CGFloat
    public var brightness: CGFloat

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    public var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let v = brightness, s = saturation
        guard s > 0 else { return (v, v, v) }
        var h = hue * 6
        if h >= 6 { h = 0 }
        let i = Int(h), f = h - CGFloat(i)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    public var hex: String {
        let c = rgb
        return loomFormatRGBHex(red: c.red, green: c.green, blue: c.blue)
    }

    static func rgb(_ s: String) -> UInt32? {
        var body = Substring(s)
        if body.hasPrefix("#") { body = body.dropFirst() }
        guard body.count >= 6 else { return nil }
        return UInt32(body.prefix(6), radix: 16)
    }
}

struct ColorPickerGeometry {
    enum Part { case color, brightness }

    static let inset: CGFloat = 42
    static let knobSide: CGFloat = 45
    static let pointerSize = CGSize(width: 12, height: 42)

    let size: CGSize

    var colorHeight: CGFloat { size.height - 40 }
    var barFrame: CGRect { CGRect(x: Self.inset, y: colorHeight, width: size.width - Self.inset * 2, height: 29) }

    func knobOrigin(_ hsv: LoomHSV) -> CGPoint {
        let side = Self.knobSide
        let x = -side / 2 + size.width * hsv.hue
        let y = -side / 2 + colorHeight * (1 - hsv.saturation)
        return CGPoint(x: max(0, min(x, size.width - side)), y: max(0, min(y, colorHeight - side)))
    }

    func pointerFrame(_ brightness: CGFloat) -> CGRect {
        let x = Self.inset - Self.pointerSize.width / 2 + barFrame.size.width * (1 - brightness)
        return CGRect(origin: CGPoint(x: x, y: size.height - 46), size: Self.pointerSize)
    }

    func pick(_ part: Part, at location: CGPoint, clampX: Bool, from hsv: LoomHSV) -> LoomHSV {
        var next = hsv
        switch part {
        case .color:
            let x = clampX ? min(max(location.x, 1), size.width) : location.x
            next.hue = max(0, min(1, x / size.width))
            next.saturation = max(0, min(1, 1 - location.y / colorHeight))
        case .brightness:
            let bar = barFrame
            next.brightness = max(0, min(1, 1 - (location.x - bar.minX) / bar.width))
        }
        return next
    }
}
