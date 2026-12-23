import Foundation
import LoomCore

public enum LoomSearchFieldGeometry {
    public struct BareInsets: Equatable {
        public let top: CGFloat
        public let left: CGFloat
        public let bottom: CGFloat
        public let right: CGFloat

        public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
            self.top = top
            self.left = left
            self.bottom = bottom
            self.right = right
        }
    }

    public struct GlyphMetrics: Equatable {
        public let factor: CGFloat
        public let pixelSide: Int

        public init(factor: CGFloat, pixelSide: Int) {
            self.factor = factor
            self.pixelSide = pixelSide
        }
    }

    public static func bareInsets(stripWheel: Bool, leading: CGFloat, trailing: CGFloat) -> BareInsets? {
        guard stripWheel else { return nil }
        return BareInsets(top: 0, left: leading, bottom: 0, right: trailing)
    }

    public static func borderWidth(isBare: Bool, width: CGFloat) -> CGFloat {
        isBare ? 0 : width
    }

    public static func glyphMetrics(_ icon: LoomSearchFieldIcon, scale: CGFloat) -> GlyphMetrics {
        let factor = max(1, scale)
        return GlyphMetrics(factor: factor, pixelSide: max(1, Int((icon.side * factor).rounded())))
    }
}
