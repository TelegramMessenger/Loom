import Foundation
import LoomCore

struct MetalGlassFieldPlan {
    let width: Int
    let height: Int
    let distances: (zero: Double, one: Double)
    let cacheKey: String

    init?(rect: CGRect, scale: Double, bounds: @autoclosure () -> CGRect,
          distances: (zero: Double, one: Double)?, dark: Bool) {
        guard let (width, height) = MetalGlassPathSDF.pixelSize(width: Double(rect.width), height: Double(rect.height), scale: scale) else { return nil }
        let box = bounds()
        let levels = distances ?? MetalGlassPathSDF.distances(side: Double(min(box.width, box.height)), dark: dark)
        self.width = width
        self.height = height
        self.distances = levels
        cacheKey = "\(box.minX)/\(box.minY)/\(box.width)/\(box.height)/\(rect.minX)/\(rect.minY)/\(width)x\(height)/\(scale)/\(levels)"
    }

    func shouldClearCache(heldFields: Int, heldPixels: Int) -> Bool {
        heldFields >= MetalGlassPathSDF.cachedFields || heldPixels + width * height > MetalGlassPathSDF.cachedFieldPixels
    }
}
