import Foundation
import LoomGeometry

struct PixelPivot: Equatable {
    private(set) var point = CGPoint.zero

    init() {}

    init(size: CGSize, scale: CGFloat) {
        point = CGPoint(x: (size.width / 2 * scale).rounded(.down) / scale, y: (size.height / 2 * scale).rounded(.down) / scale)
    }

    func scaled(_ s: CGFloat) -> LoomTransform3D {
        LoomTransform3D.identity.translatedBy(x: point.x, y: point.y, z: 0).scaledBy(x: s, y: s, z: 1).translatedBy(x: -point.x, y: -point.y, z: 0)
    }
}
