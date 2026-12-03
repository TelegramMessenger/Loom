#if os(iOS)
import LoomPlatform

enum LoomDisplayOptions {
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    static var reduceTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }
}
#endif
