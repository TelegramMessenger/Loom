import Foundation
import LoomCore
import LoomCoreAnimation
import QuartzCore

public final class LoomQuartzRenderer {
    private final class Binding {
        weak var target: CALayer?

        init(_ target: CALayer) {
            self.target = target
        }
    }

    private let targets = NSMapTable<LoomAnimationLayer, Binding>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )
    private let owners = NSMapTable<CALayer, LoomAnimationLayer>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory
    )
    private var bindingRevision = 0

    public init() {}

    public func state(of target: LoomHostLayer) -> LoomLayerState {
        guard let target = target.appKitLayer else { return LoomLayerState() }
        return LoomLayerState(positionX: target.position.x, positionY: target.position.y, opacity: Double(target.opacity))
    }

    @discardableResult public func bind(_ layer: LoomAnimationLayer, to target: LoomHostLayer) -> LoomAnimationLayer? {
        target.appKitLayer.flatMap { bind(layer, to: $0) }
    }

    @discardableResult public func bind(_ layer: LoomAnimationLayer, to target: CALayer) -> LoomAnimationLayer? {
        guard layer.isAttached else { return nil }
        unbind(layer)
        let previous = owners.object(forKey: target)
        if let previous {
            targets.removeObject(forKey: previous)
        }
        targets.setObject(Binding(target), forKey: layer)
        owners.setObject(layer, forKey: target)
        layer.synchronizeRenderer {
            LoomLayerTransaction.still {
                let state = layer.presentation
                target.position = CGPoint(x: state.positionX, y: state.positionY)
                guard layer.isAttached, targets.object(forKey: layer)?.target === target else { return }
                target.opacity = Float(state.opacity)
            }
        }
        return previous
    }

    public func unbind(_ layer: LoomAnimationLayer) {
        bindingRevision &+= 1
        if let target = targets.object(forKey: layer)?.target {
            owners.removeObject(forKey: target)
        }
        targets.removeObject(forKey: layer)
    }

    public func render(_ updates: [LoomAnimationUpdate]) {
        guard !updates.isEmpty else { return }
        LoomLayerTransaction.still {
            var lastLayer: LoomAnimationLayer?
            var lastBinding: Binding?
            var lastBindingRevision = bindingRevision
            for update in updates {
                guard update.layer.isAttached, update.layer.presentation[update.property] == update.value else { continue }
                if lastLayer !== update.layer || lastBindingRevision != bindingRevision {
                    lastLayer = update.layer
                    lastBindingRevision = bindingRevision
                    lastBinding = targets.object(forKey: update.layer)
                }
                guard let target = lastBinding?.target else { continue }
                switch update.property {
                case .positionX: target.position.x = CGFloat(update.value)
                case .positionY: target.position.y = CGFloat(update.value)
                case .opacity: target.opacity = Float(update.value)
                }
            }
        }
    }
}

public enum LoomLayerTransaction {
    private static let scope = LoomTransactionScope(begin: { CATransaction.begin() }, disableActions: disableActions, commit: commit)

    public static func begin(animated: Bool = true) { scope.begin(animated: animated) }
    public static func commit() { CATransaction.commit() }
    public static func flush() { CATransaction.flush() }
    public static func disableActions() { CATransaction.setDisableActions(true) }
    public static func joinRunLoopCommit() { CATransaction.setValue(true, forKey: "loom.frame") }
    public static func onCompletion(_ block: @escaping () -> Void) { CATransaction.setCompletionBlock(block) }
    public static func still(_ changes: () -> Void) { scope.still(changes) }
}
