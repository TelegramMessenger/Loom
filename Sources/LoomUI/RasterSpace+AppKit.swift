#if os(macOS)
import LoomPlatform

extension LoomRasterSpace {
    static func of(_ window: NSWindow?) -> LoomCGColorSpace {
        guard let window else { return sRGB }
        return canonical(window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace)
    }
}
#endif
