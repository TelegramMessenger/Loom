import Foundation
import LoomCore

struct LoomGlassPlacementFrame: Equatable {
    var position: CGPoint
    var bounds: CGRect
    let anchor: CGPoint

    var origin: CGPoint {
        CGPoint(x: position.x - anchor.x * bounds.width, y: position.y - anchor.y * bounds.height)
    }

    var unrotatedFrame: CGRect {
        CGRect(origin: origin, size: bounds.size)
    }

    static func adjustedInitialFrame(_ initial: CGRect, sampled: Self, model: Self, isMember: Bool) -> CGRect {
        var result = initial
        let dw = sampled.bounds.width - model.bounds.width
        let dh = sampled.bounds.height - model.bounds.height
        result.origin.x += sampled.position.x - model.position.x - model.anchor.x * dw
        result.origin.y += sampled.position.y - model.position.y - model.anchor.y * dh
        if isMember {
            result.size.width += dw
            result.size.height += dh
        } else {
            result.origin.x -= sampled.bounds.minX - model.bounds.minX
            result.origin.y -= sampled.bounds.minY - model.bounds.minY
        }
        return result
    }
}
