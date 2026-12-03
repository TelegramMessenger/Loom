#if os(macOS)
import LoomPlatform

extension LoomColor {
    public func loomHex(in colorSpace: NSColorSpace, uppercase: Bool = true) -> String? {
        usingColorSpace(colorSpace)?.loomHexDigits(uppercase: uppercase)
    }

    var loomSRGB: LoomColor? { usingColorSpace(.sRGB) }
    var loomDeviceRGB: LoomColor? { usingColorSpace(.deviceRGB) }

    var loomRGBA: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        guard let n = usingType(.componentBased), n.numberOfComponents >= 3 else { return nil }
        return (n.redComponent, n.greenComponent, n.blueComponent, n.alphaComponent)
    }
}
#endif
