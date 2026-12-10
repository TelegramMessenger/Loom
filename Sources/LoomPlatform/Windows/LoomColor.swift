#if os(Windows)
import Foundation
import LoomGeometry
import LoomUICore

public typealias LoomColor = LoomPlatformColor

public final class LoomPlatformColor: Hashable, Sendable {
    public let cgColor: LoomCGColor

    private init(_ color: LoomCGColor) {
        cgColor = color
    }

    public init?(cgColor color: LoomCGColor) {
        cgColor = color
    }

    public convenience init(white: CGFloat, alpha: CGFloat) {
        self.init(srgbRed: white, green: white, blue: white, alpha: alpha)
    }

    public convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(LoomCGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
    }

    public convenience init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public convenience init(deviceRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    public static let black = LoomPlatformColor(white: 0, alpha: 1)
    public static let white = LoomPlatformColor(white: 1, alpha: 1)
    public static let clear = LoomPlatformColor(white: 0, alpha: 0)
    public static let gray = LoomPlatformColor(white: 0.5, alpha: 1)
    public static let labelColor = LoomPlatformColor(white: 0, alpha: 0.85)
    public static let secondaryLabelColor = LoomPlatformColor(white: 0, alpha: 0.5)
    public static let textColor = LoomPlatformColor(white: 0, alpha: 1)
    public static let separatorColor = LoomPlatformColor(white: 0, alpha: 0.1)
    public static let selectedTextBackgroundColor = LoomPlatformColor(srgbRed: 0, green: 120 / 255, blue: 212 / 255, alpha: 0.3)
    public static let controlAccentColor = LoomPlatformColor(srgbRed: 0, green: 120 / 255, blue: 212 / 255, alpha: 1)
    public static let lightGray = LoomPlatformColor(white: 2.0 / 3, alpha: 1)

    public func withAlphaComponent(_ alpha: CGFloat) -> LoomPlatformColor {
        LoomPlatformColor(cgColor.copy(alpha: alpha) ?? cgColor)
    }

    public static func == (lhs: LoomPlatformColor, rhs: LoomPlatformColor) -> Bool {
        lhs.cgColor == rhs.cgColor
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(cgColor)
    }
}
#endif
