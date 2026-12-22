#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit

enum GPUIMirrorKind: UInt8 {
    case plain, shape, gradient, replicator, emitter, transform, material, native, backdrop
    var isSpecial: Bool { self != .plain && self != .transform && self != .native && self != .backdrop }
}

struct GPUIMirrorNode {
    let state: GPUILayerState
    var space: GPUIMirrorSpace
    var layer: CALayer { state.layer }
    var shown: CALayer { state.shown }
    var kind: GPUIMirrorKind { state.kind }
    var bounds: CGRect { state.geometry.bounds }
    var rect: CGRect { space.rect(bounds) }
    var radii: GPUIRadii {
        if kind == .material, #available(macOS 26.0, *), let glass = layer.delegate as? NSGlassEffectView {
            return space.radii(glass.cornerRadius, corners: .init(rawValue: 15), size: bounds.size)
        }
        guard state.cornerRadius > 0 else { return .zero }
        guard state.isContinuous else { return space.radii(state.cornerRadius, corners: state.maskedCorners, size: bounds.size) }
        var radii = space.radii(continuousRadius(state.cornerRadius, corners: state.maskedCorners), corners: state.maskedCorners, size: bounds.size)
        radii.continuous = !radii.isZero
        return radii
    }

    private func continuousRadius(_ radius: CGFloat, corners: CACornerMask) -> CGFloat {
        let everyCorner: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        let sideWithoutStraightPart = 2 * CALayer.loomContinuousCornerExpansion * radius
        guard bounds.width == bounds.height, abs(bounds.width - sideWithoutStraightPart) < 1, corners.isSuperset(of: everyCorner) else { return radius }
        let radiusCoreAnimationDraws = radius * bounds.width / sideWithoutStraightPart
        return radiusCoreAnimationDraws
    }
}

enum GPUIMirrorPainted {
    case unsupported
    case paint
    case subtree
}

protocol GPUIMirrorHook: AnyObject {
    func paint(_ node: GPUIMirrorNode, in mirror: GPUIMirror) -> GPUIMirrorPainted
    func clip(_ mask: GPUILayerState, of owner: GPUIMirrorNode, in mirror: GPUIMirror) -> (rect: CGRect, radii: GPUIRadii)?
    func shown(_ layer: CALayer, delay: Double, in mirror: GPUIMirror) -> CALayer?
}

extension GPUIMirrorHook {
    func clip(_ mask: GPUILayerState, of owner: GPUIMirrorNode, in mirror: GPUIMirror) -> (rect: CGRect, radii: GPUIRadii)? { nil }
    func shown(_ layer: CALayer, delay: Double, in mirror: GPUIMirror) -> CALayer? { nil }
}
#endif
