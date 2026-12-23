import Foundation
import LoomCore

struct LoomRasterPlan: Equatable {
    let rect: CGRect
    let scale: CGFloat
    let flipped: Bool
    let width: Int
    let height: Int

    init?(_ rect: CGRect, scale: CGFloat, flipped: Bool) {
        guard LoomRuntimeLimits.isSane(rect), scale > 0,
              let pixels = LoomRuntimeLimits.bitmap(width: rect.size.width, height: rect.size.height, scale: scale) else { return nil }
        self.rect = rect
        self.scale = scale
        self.flipped = flipped
        width = pixels.width
        height = pixels.height
    }

    func place(scaleBy: (CGFloat, CGFloat) -> Void, translateBy: (CGFloat, CGFloat) -> Void) {
        scaleBy(scale, scale)
        if flipped {
            translateBy(0, rect.height)
            scaleBy(1, -1)
        }
        translateBy(-rect.minX, -rect.minY)
    }
}
