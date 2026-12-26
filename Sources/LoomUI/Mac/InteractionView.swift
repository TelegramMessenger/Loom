import LoomCore
import LoomCoreAnimationCA
import LoomGeometry

final class LoomInteractionLayer: CALayer {
    var onOpacity: (() -> Void)?

    override var opacity: Float {
        didSet { if opacity != oldValue { onOpacity?() } }
    }
}

private extension CALayer {
    var interactionContents: CGImage? {
        guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }
}

extension LoomView: LoomInteractionHost {
    var interactionScale: CGFloat { window?.loomRasterScale ?? 2 }
    func interactionFrame(_ element: Element) -> CGRect { rect(of: element) }
    func interactionDidChange() { invalidateRenderedText() }

    func concealElement(_ element: Element, _ hidden: Bool) {
        guard let layer = element.renderObject as? CALayer, layer.isHidden != hidden else { return }
        LoomLayerTransaction.still { layer.isHidden = hidden }
    }

    func interactionPicture(of element: Element) -> LoomInteractionPicture<LoomPixelImage> {
        let own = element.renderObject as? CALayer, source = (own as? LoomLayer)?.hosted as? LoomInteractionSnapshotSource
        return LoomInteractionPicture(supplied: source.map(\.interactionSnapshot), hasChildren: own?.sublayers?.isEmpty == false, contents: own?.interactionContents)
    }

    func drawnPicture(of element: Element, on canvas: LoomInteractionCanvas) -> LoomPixelImage? {
        let own = element.renderObject as? CALayer
        guard let root = layer, let context = CGContext(data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(canvas.width),
                                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: LoomBitmap.bgra) else { return nil }
        context.concatenate(canvas.transform)
        LoomInteractionRules.whileShown(own?.isHidden == true, { own?.isHidden = $0 }) { root.render(in: context) }
        return context.makeImage()
    }
}

extension LoomView {
    func followGlassPress(_ glass: Element, press: CATransform3D?, spring: LoomSpring?) {
        guard let change = LoomPressedGlass.update(&pressedGlass, element: glass, layer: glass.renderObject as? CALayer, press: press, collect: { entry in
            for e in renderer.controls.values where e.isDescendant(of: glass) {
                if let view = nativeView(for: e) { entry.views.insert(view) }
            }
        }) else { return }
        for view in change.views { followPress(view.layer, fallback: view.superview?.layer, change.entry, spring: spring) }
    }

    func dropReleasedGlass() {
        for (key, entry) in pressedGlass where entry.released {
            pressedGlass[key] = nil
            for view in entry.views.live { followPress(view.layer, fallback: nil, nil, spring: nil) }
        }
    }
}

extension LoomHostedSubviewPressModel.Change {
    func animate(in view: LoomView, key: String) {
        let center = view.convertToLayer(CGPoint(x: region.rect.midX, y: region.rect.midY))
        for subview in view.subviews where region.rect.contains(subview.frame) {
            guard let layer = subview.layer else { continue }
            let target = CATransform3D(region.transform(center: center, anchor: layer.position))
            let spring = LoomView.pressSpring(keyPath: "transform", on: pressed)
            let values = GlassPressDispatchPolicy.endpoints(pressed: pressed, identity: CATransform3DIdentity, target: target)
            spring.fromValue = NSValue(caTransform3D: values.from)
            spring.toValue = NSValue(caTransform3D: values.to)
            layer.add(spring, forKey: key)
        }
    }
}
