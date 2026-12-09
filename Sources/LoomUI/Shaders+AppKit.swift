#if os(macOS)
import LoomPlatform
import Metal

extension LoomShaderState {
    var displaySpace: CGColorSpace {
        let w = window
        return w?.colorSpace?.cgColorSpace ?? (w?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? LoomRasterSpace.sRGB
    }
}
#endif
