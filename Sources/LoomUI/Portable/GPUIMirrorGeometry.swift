import Foundation

enum GPUIMirrorKind: UInt8 {
    case plain, shape, gradient, replicator, emitter, transform, material, native, backdrop
    var isSpecial: Bool { self != .plain && self != .transform && self != .native && self != .backdrop }
}

enum GPUIMirrorPainted {
    case unsupported
    case paint
    case subtree
}

struct GPUIRadii: Equatable {
    static let zero = GPUIRadii()
    var topLeft: Float = 0
    var topRight: Float = 0
    var bottomRight: Float = 0
    var bottomLeft: Float = 0
    var continuous = false

    init(topLeft: Float = 0, topRight: Float = 0, bottomRight: Float = 0, bottomLeft: Float = 0, continuous: Bool = false) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
        self.continuous = continuous
    }

    init(all radius: Float) { self.init(topLeft: radius, topRight: radius, bottomRight: radius, bottomLeft: radius) }

    init(radius: CGFloat, size: CGSize, scale: CGFloat, flipped: Bool,
         minY: (left: Bool, right: Bool), maxY: (left: Bool, right: Bool), continuousExpansion: CGFloat? = nil) {
        guard radius > 0 else {
            self = .zero
            return
        }
        var adjusted = radius
        if let expansion = continuousExpansion, size.width == size.height, minY.left, minY.right, maxY.left, maxY.right {
            let side = 2 * expansion * radius
            if side > 0, abs(size.width - side) < 1 { adjusted = radius * size.width / side }
        }
        let value = Float(min(adjusted, size.width / 2, size.height / 2) * scale)
        let top = flipped ? minY : maxY
        let bottom = flipped ? maxY : minY
        self.init(topLeft: top.left ? value : 0, topRight: top.right ? value : 0,
                  bottomRight: bottom.right ? value : 0, bottomLeft: bottom.left ? value : 0)
        continuous = continuousExpansion != nil && !isZero
    }

    func scaled(by ratio: Float) -> GPUIRadii {
        GPUIRadii(topLeft: topLeft * ratio, topRight: topRight * ratio, bottomRight: bottomRight * ratio, bottomLeft: bottomLeft * ratio, continuous: continuous)
    }

    var curveBytes: Int { continuous ? 4 : 0 }
    var isZero: Bool { topLeft == 0 && topRight == 0 && bottomRight == 0 && bottomLeft == 0 }
}
