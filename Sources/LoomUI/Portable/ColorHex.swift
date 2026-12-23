import Foundation

private let loomHexUpperDigits: [UInt8] = Array("0123456789ABCDEF".utf8)
private let loomHexLowerDigits: [UInt8] = Array("0123456789abcdef".utf8)

@inline(__always)
private func loomColorByte(_ component: CGFloat) -> Int {
    Int((min(1, max(0, component)) * 255).rounded())
}

@inline(__always)
func loomFormatRGBHex(red: CGFloat, green: CGFloat, blue: CGFloat, uppercase: Bool = false) -> String {
    let r = loomColorByte(red)
    let g = loomColorByte(green)
    let b = loomColorByte(blue)
    let digits = uppercase ? loomHexUpperDigits : loomHexLowerDigits
    let bytes: [UInt8] = [
        0x23,
        digits[r >> 4], digits[r & 15],
        digits[g >> 4], digits[g & 15],
        digits[b >> 4], digits[b & 15]
    ]
    return String(decoding: bytes, as: UTF8.self)
}

@inline(__always)
func loomFormatRGBAHex(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat, uppercase: Bool = true) -> String {
    let r = loomColorByte(red)
    let g = loomColorByte(green)
    let b = loomColorByte(blue)
    let a = loomColorByte(alpha)
    let digits = uppercase ? loomHexUpperDigits : loomHexLowerDigits
    let bytes: [UInt8] = [
        0x23,
        digits[r >> 4], digits[r & 15],
        digits[g >> 4], digits[g & 15],
        digits[b >> 4], digits[b & 15],
        digits[a >> 4], digits[a & 15]
    ]
    return String(decoding: bytes, as: UTF8.self)
}
