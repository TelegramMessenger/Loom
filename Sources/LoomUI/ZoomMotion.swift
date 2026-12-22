import AppKit
import LoomCore
import LoomGeometry

struct LoomZoomGroup {
    var scale: CGFloat
    var oldFrame: CGRect
    var newFrame: CGRect
}

extension Renderer {
    static let zoomAnimationKey = "transform"
    static let zoomRadiusKey = "cornerRadius"

    static func loomRect(_ rect: CGRect) -> LoomRect {
        LoomRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    static func loomSize(_ size: CGSize) -> LoomSize {
        LoomSize(width: size.width, height: size.height)
    }

    static func cgTransform(_ transform: LoomTransform) -> CATransform3D {
        CATransform3D(
            m11: transform.a, m12: transform.b, m13: 0, m14: 0,
            m21: transform.c, m22: transform.d, m23: 0, m24: 0,
            m31: 0, m32: 0, m33: 1, m34: 0,
            m41: transform.tx, m42: transform.ty, m43: 0, m44: 1
        )
    }

    static func plainZoomTransform(_ transform: CATransform3D) -> Bool {
        transform.m12 == 0 && transform.m13 == 0 && transform.m14 == 0 && transform.m21 == 0 && transform.m23 == 0 && transform.m24 == 0
            && transform.m31 == 0 && transform.m32 == 0 && transform.m33 == 1 && transform.m34 == 0 && transform.m44 == 1
            && transform.m11 > 0 && transform.m22 > 0
    }

    static func zoomScale(of transform: CATransform3D) -> CGFloat {
        hypot(transform.m11, transform.m12)
    }

    func visualFrameInRoot(_ layer: CALayer) -> CGRect {
        if let shown = layer.presentation() {
            return shown.convert(shown.bounds, to: root.presentation() ?? root)
        }
        return layer.convert(layer.bounds, to: root)
    }

    func modelFrameInRoot(_ layer: CALayer) -> CGRect {
        layer.convert(layer.bounds, to: root)
    }

    func zoomEligible(_ e: Element, layer l: LoomLayer, oldVisual: CGRect, newSize: CGSize, animated: Bool, created: Bool, still: Bool) -> Bool {
        guard animated, !created, !still, zoomGroup == nil else { return false }
        guard e.layoutParent?.isLazyGrid == true else { return false }
        guard !e.children.isEmpty || (l.sublayers?.isEmpty == false) else { return false }
        guard l.pressTransform == nil, l.keyframes == nil else { return false }
        let style = e.style
        guard style.rotation == 0, style.scale == 1, style.scaleX == 1, style.scaleY == 1, style.offsetX == 0, style.offsetY == 0 else { return false }
        guard case .null = style.rotation3D, case .null = style.transform else { return false }
        let shown = l.presentation() ?? l
        guard Renderer.plainZoomTransform(shown.transform) else { return false }
        return LoomUniformScale.isUniform(from: Renderer.loomSize(oldVisual.size), to: Renderer.loomSize(newSize))
    }

    func withoutLayerActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    func clearGeometryAnimations(_ layer: CALayer) {
        layer.removeAnimation(forKey: "position")
        layer.removeAnimation(forKey: "bounds")
        layer.removeAnimation(forKey: "bounds.size")
        layer.removeAnimation(forKey: "bounds.origin")
    }

    func applyZoomFlip(_ layer: LoomLayer, from oldVisual: CGRect, to newFrame: CGRect, curve: LoomCurve, anchor: CGPoint, compensateRadius: Bool) {
        let shown = layer.presentation() ?? layer
        let fromScale = max(oldVisual.width / max(newFrame.width, 0.0001), 0.0001)
        let fromVisualRadius = shown.cornerRadius * max(Renderer.zoomScale(of: shown.transform), 0.0001)
        let old = Renderer.loomRect(oldVisual)
        let new = Renderer.loomRect(newFrame)
        guard let flip = LoomUniformScale.flip(from: old, to: new, anchor: LoomPoint(x: anchor.x, y: anchor.y)) else { return }
        let start = Renderer.cgTransform(flip)
        let end = layer.transform
        withoutLayerActions {
            self.clearGeometryAnimations(layer)
            layer.removeAnimation(forKey: Renderer.zoomAnimationKey)
            layer.transform = end
        }
        if !CATransform3DEqualToTransform(start, end) {
            layer.add(curve.animation(keyPath: "transform", from: NSValue(caTransform3D: start), to: NSValue(caTransform3D: end)), forKey: Renderer.zoomAnimationKey)
            layer.mayMove = true
        }
        if compensateRadius {
            applyZoomRadius(layer, fromVisualRadius: fromVisualRadius, fromScale: fromScale, endRadius: min(layer.modelCornerRadius, min(newFrame.width, newFrame.height) / 2), curve: curve)
        }
    }

    func applyZoomRadius(_ layer: LoomLayer, fromVisualRadius: CGFloat, fromScale: CGFloat, endRadius: CGFloat, curve: LoomCurve) {
        let startModel = LoomUniformScale.modelRadius(visual: fromVisualRadius, scale: fromScale)
        withoutLayerActions {
            layer.removeAnimation(forKey: Renderer.zoomRadiusKey)
            layer.cornerRadius = endRadius
        }
        guard abs(fromVisualRadius - endRadius) > 0.01 || abs(startModel - endRadius) > 0.01 else { return }
        layer.add(curve.animation(keyPath: "cornerRadius", from: NSNumber(value: Double(startModel)), to: NSNumber(value: Double(endRadius))), forKey: Renderer.zoomRadiusKey)
    }

    func settleZoomDescendant(_ layer: LoomLayer, oldVisual: CGRect?, host: CALayer, curve: LoomCurve?, created: Bool) {
        withoutLayerActions {
            self.clearGeometryAnimations(layer)
        }
        guard let group = zoomGroup, let oldVisual, !created, let curve else {
            withoutLayerActions {
                layer.removeAnimation(forKey: Renderer.zoomAnimationKey)
                if layer.pressTransform == nil, layer.animation(forKey: Renderer.zoomAnimationKey) == nil, !CATransform3DIsIdentity(layer.transform) {
                    layer.transform = CATransform3DIdentity
                }
            }
            return
        }
        let newVisual = modelFrameInRoot(layer)
        let expected = mappedZoomFrame(newVisual, group: group)
        if LoomUniformScale.framesMatch(Renderer.loomRect(expected), Renderer.loomRect(oldVisual)) {
            withoutLayerActions {
                layer.removeAnimation(forKey: Renderer.zoomAnimationKey)
                if layer.pressTransform == nil { layer.transform = CATransform3DIdentity }
            }
            return
        }
        let desiredStartRoot = inverseMappedZoomFrame(oldVisual, group: group)
        let desiredStart = root.convert(desiredStartRoot, to: layer.superlayer ?? host)
        applyZoomFlip(layer, from: desiredStart, to: layer.frame, curve: curve, anchor: layer.anchorPoint, compensateRadius: layer.modelCornerRadius > 0)
    }

    func mappedZoomFrame(_ frame: CGRect, group: LoomZoomGroup) -> CGRect {
        mappedFrame(frame, from: group.newFrame, to: group.oldFrame)
    }

    func inverseMappedZoomFrame(_ frame: CGRect, group: LoomZoomGroup) -> CGRect {
        mappedFrame(frame, from: group.oldFrame, to: group.newFrame)
    }

    func mappedFrame(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let corners = [
            LoomPoint(x: frame.minX, y: frame.minY),
            LoomPoint(x: frame.maxX, y: frame.minY),
            LoomPoint(x: frame.minX, y: frame.maxY),
            LoomPoint(x: frame.maxX, y: frame.maxY)
        ].compactMap { LoomUniformScale.maps($0, from: Renderer.loomRect(from), to: Renderer.loomRect(to)) }
        guard corners.count == 4 else { return frame }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}
