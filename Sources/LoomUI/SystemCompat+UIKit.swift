#if os(iOS)
import LoomPlatform

public extension LoomFont {
    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFont.Weight) -> LoomFont {
        monospacedSystemFont(ofSize: size, weight: weight)
    }
}

public extension LoomColor {
    static var loomSeparator: LoomColor { .separator }

    static var loomIndigo: LoomColor { .systemIndigo }

    static var loomAccent: LoomColor { .tintColor }
}
#endif
