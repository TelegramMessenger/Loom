import Foundation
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
        for change in model.begin(at: point, in: view.hostedSubviewPressRegions) { animate(change, in: view) }
    }

    func move(to point: CGPoint, in view: LoomView) {
        if let change = model.move(to: point) { animate(change, in: view) }
    }

    func end(in view: LoomView) {
        if let change = model.end() { animate(change, in: view) }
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

    public func isGlassGrouped(id: String) -> Bool {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return false }
        return l.surface?.hostedGlass?.group != nil
    }

    public func hostedGlassGroup(id: String) -> LoomHostedGlassGroup? {
        guard let e = element(id: id), let l = e.renderObject as? LoomLayer else { return nil }
        return l.surface?.hostedGlass?.group?.group
    }
}
