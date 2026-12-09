import LoomPlatform

let loomHexUpperDigits: [UInt8] = Array("0123456789ABCDEF".utf8)
let loomHexLowerDigits: [UInt8] = Array("0123456789abcdef".utf8)

@inline(__always)
func loomColorByte(_ component: CGFloat) -> Int {
    Int((min(1, max(0, component)) * 255).rounded())
}

@inline(__always)
func loomFormatRGBHex(red: CGFloat, green: CGFloat, blue: CGFloat, uppercase: Bool = false) -> String {
    let r = loomColorByte(red)
    let g = loomColorByte(green)
    let b = loomColorByte(blue)
    let digits = uppercase ? loomHexUpperDigits : loomHexLowerDigits
    var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
        0x23,
        digits[r >> 4], digits[r & 15],
        digits[g >> 4], digits[g & 15],
        digits[b >> 4], digits[b & 15]
    )
    return withUnsafeBytes(of: &bytes) { String(decoding: $0, as: UTF8.self) }
}

extension LoomColor {
    public var loomSRGBHex: String {
        loomSRGBHex(uppercase: true)
    }

    public func loomSRGBHex(uppercase: Bool = true, fallback: String = "#00000000") -> String {
        loomHex(in: .sRGB, uppercase: uppercase) ?? fallback
    }

    public func loomDeviceRGBHex(uppercase: Bool = true, fallback: String = "#00000000") -> String {
        loomHex(in: .deviceRGB, uppercase: uppercase) ?? fallback
    }
}
