#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

public extension LoomFont {
    static func loomMonospaced(ofSize size: CGFloat, weight: LoomFont.Weight) -> LoomFont {
        monospacedSystemFont(ofSize: size, weight: weight)
    }

    func loomRounded(size: CGFloat) -> LoomFont? { nil }
}

public extension LoomColor {
    static var loomSeparator: LoomColor { separatorColor }

    static var loomIndigo: LoomColor { LoomColor(srgbRed: 88 / 255, green: 86 / 255, blue: 214 / 255, alpha: 1) }

    static var loomAccent: LoomColor { controlAccentColor }
}
#endif
