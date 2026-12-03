#if os(iOS)
import LoomPlatform

extension LoomColor {
    var loomSRGB: LoomColor? { CGColorSpace(name: CGColorSpace.sRGB).flatMap(loomConverted) }
    var loomDeviceRGB: LoomColor? { loomConverted(to: CGColorSpaceCreateDeviceRGB()) }

    var loomRGBA: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)? {
        guard cgColor.colorSpace?.model == .rgb, let c = cgColor.components, c.count >= 4 else { return nil }
        return (c[0], c[1], c[2], c[3])
    }

    private func loomConverted(to space: CGColorSpace) -> LoomColor? {
        cgColor.converted(to: space, intent: .defaultIntent, options: nil).map(LoomColor.init(cgColor:))
    }
}
#endif
