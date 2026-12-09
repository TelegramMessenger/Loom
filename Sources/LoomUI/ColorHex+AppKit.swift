#if os(macOS)
import LoomPlatform

extension LoomColor {
    public func loomHex(in colorSpace: NSColorSpace, uppercase: Bool = true) -> String? {
        guard let converted = usingColorSpace(colorSpace) else { return nil }
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        converted.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let r = loomColorByte(red)
        let g = loomColorByte(green)
        let b = loomColorByte(blue)
        let a = loomColorByte(alpha)
        let digits = uppercase ? loomHexUpperDigits : loomHexLowerDigits
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
            0x23,
            digits[r >> 4], digits[r & 15],
            digits[g >> 4], digits[g & 15],
            digits[b >> 4], digits[b & 15],
            digits[a >> 4], digits[a & 15]
        )
        return withUnsafeBytes(of: &bytes) { String(decoding: $0, as: UTF8.self) }
    }
}
#endif
