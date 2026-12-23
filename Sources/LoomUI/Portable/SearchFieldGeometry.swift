import Foundation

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
        public let side: CGFloat
        public let factor: CGFloat
        public let pixelSide: Int
        public let lineWidth: CGFloat

        public init(side: CGFloat, factor: CGFloat, pixelSide: Int, lineWidth: CGFloat) {
            self.side = side
            self.factor = factor
            self.pixelSide = pixelSide
            self.lineWidth = lineWidth
        }
    }

    public static func bareInsets(stripWheel: Bool, leading: CGFloat, trailing: CGFloat) -> BareInsets? {
        guard stripWheel else { return nil }
        return BareInsets(top: 0, left: leading, bottom: 0, right: trailing)
    }

    public static func borderWidth(isBare: Bool, width: CGFloat) -> CGFloat {
        isBare ? 0 : width
    }

    public static func glyphMetrics(clear: Bool, scale: CGFloat) -> GlyphMetrics {
        let side: CGFloat = clear ? 16 : 20
        let factor = max(1, scale)
        let pixelSide = max(1, Int((side * factor).rounded()))
        return GlyphMetrics(side: side, factor: factor, pixelSide: pixelSide, lineWidth: 1.5)
    }
}
