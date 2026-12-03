#if os(iOS)
import LoomPlatform

extension LoomRasterSpace {
    static func of(_ window: UIWindow?) -> CGColorSpace {
        guard let window, window.traitCollection.displayGamut == .P3 else { return sRGB }
        return canonical(CGColorSpace(name: CGColorSpace.displayP3))
    }
}
#endif
