import Foundation

public struct LoomRasterPlan: Equatable {
    public struct Pixels: Equatable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public let rect: CGRect
    public let scale: CGFloat
    public let flipped: Bool
    public let width: Int
    public let height: Int

    public init?(_ rect: CGRect, scale: CGFloat, flipped: Bool) {
        guard LoomRuntimeLimits.isSane(rect), scale > 0,
              let pixels = LoomRuntimeLimits.bitmap(width: rect.size.width, height: rect.size.height, scale: scale) else { return nil }
        self.rect = rect
        self.scale = scale
        self.flipped = flipped
        width = pixels.width
        height = pixels.height
    }

    public static func cut(_ rect: CGRect, from canvas: CGSize, scale: CGFloat) -> Pixels? {
        guard LoomRuntimeLimits.isSane(rect), !rect.isEmpty, scale > 0, let whole = LoomRuntimeLimits.bitmap(width: canvas.width, height: canvas.height, scale: scale) else { return nil }
        func edge(_ value: CGFloat, _ rounding: FloatingPointRoundingRule, _ limit: Int) -> Int {
            let pixels = value * scale, near = pixels.rounded()
            return min(limit, max(0, Int(abs(pixels - near) < 0.001 ? near : pixels.rounded(rounding))))
        }
        let x = edge(rect.minX, .down, whole.width), y = edge(rect.minY, .down, whole.height)
        let width = edge(rect.maxX, .up, whole.width) - x, height = edge(rect.maxY, .up, whole.height) - y
        return width > 0 && height > 0 ? Pixels(x: x, y: y, width: width, height: height) : nil
    }

    public func place(scaleBy: (CGFloat, CGFloat) -> Void, translateBy: (CGFloat, CGFloat) -> Void) {
        scaleBy(scale, scale)
        if flipped {
            translateBy(0, rect.height)
            scaleBy(1, -1)
        }
        translateBy(-rect.minX, -rect.minY)
    }
}
