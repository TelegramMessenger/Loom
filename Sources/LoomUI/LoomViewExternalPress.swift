import LoomCore
import LoomGeometry

public enum LoomGlassPressMotion: Equatable {
    case immediate
    case liftOn
    case liftOff

    var spring: LoomSpring? {
        switch self {
        case .immediate: return nil
        case .liftOn: return .liftOn
        case .liftOff: return .liftOff
        }
    }
}

final class LoomHostedSubviewPress {
    static let animationKey = "loom.hostedSubviewPress"

    private var model = LoomHostedSubviewPressModel()

    var isTracking: Bool { model.isTracking }

    func begin(at point: CGPoint, in view: LoomView) {
        for change in model.begin(at: point, in: view.hostedSubviewPressRegions) { change.animate(in: view, key: Self.animationKey) }
    }

    func move(to point: CGPoint, in view: LoomView) {
        if let change = model.move(to: point) { change.animate(in: view, key: Self.animationKey) }
    }

    func end(in view: LoomView) {
        if let change = model.end() { change.animate(in: view, key: Self.animationKey) }
    }
}

extension LoomView {
    func glassElement(id: String) -> Element? {
        var first: Element?
        var glass: Element?
        func visit(_ e: Element) {
            if glass != nil { return }
            if e.style.id == id {
                if first == nil { first = e }
                if (e.renderObject as? LoomLayer)?.surface?.hostedGlass != nil || LoomGlassTouch.isInteractive(e) {
                    glass = e
                    return
                }
            }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return glass ?? first
    }

    @discardableResult
    public func pressScale(_ e: Element, on: Bool) -> Bool {
        guard e.style.pressScale != 1, let l = e.appKitLayer else { return false }
        if on && !Self.allowsPressScaling { return true }
        if LoomView.pressScale(l, e.style.pressScale, on) { followPress(of: e, layer: l) }
        return true
    }

    public func hostedGlassFrame(id: String) -> CGRect? {
        guard let root = layer, let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        let slot = l.surface?.hostedGlass
        guard let target = (slot?.group == nil ? nil : slot?.placedLayers.first) ?? e.appKitLayer, let parent = target.superlayer else { return nil }
        let frame: CGRect
        if target.animationKeys()?.isEmpty == false, let presentation = target.presentation() {
            frame = presentation.frame
        } else {
            frame = target.frame
        }
        return parent.convert(frame, to: root)
    }

    public func isGlassGrouped(id: String) -> Bool {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return false }
        return l.surface?.hostedGlass?.group != nil
    }

    public func hostedGlassGroup(id: String) -> LoomHostedGlassGroup? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.group?.group
    }

    public func removeLayerAnimations(id: String) {
        element(id: id)?.appKitLayer?.removeAllAnimations()
    }
}
