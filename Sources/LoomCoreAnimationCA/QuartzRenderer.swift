import Foundation
import LoomCoreAnimation
import QuartzCore

public final class LoomQuartzRenderer {
    private let targets = NSMapTable<LoomAnimationLayer, CALayer>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory
    )
    private let owners = NSMapTable<CALayer, LoomAnimationLayer>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory
    )

    public init() {}

    @discardableResult public func bind(_ layer: LoomAnimationLayer, to target: CALayer) -> LoomAnimationLayer? {
        guard layer.isAttached else { return nil }
        unbind(layer)
        let previous = owners.object(forKey: target)
        if let previous {
            targets.removeObject(forKey: previous)
        }
        targets.setObject(target, forKey: layer)
        owners.setObject(layer, forKey: target)
        layer.synchronizeRenderer {
            withoutActions {
                let state = layer.presentation
                target.position = CGPoint(x: state.positionX, y: state.positionY)
                guard layer.isAttached, targets.object(forKey: layer) === target else { return }
                target.opacity = Float(state.opacity)
            }
        }
        return previous
    }

    public func unbind(_ layer: LoomAnimationLayer) {
        if let target = targets.object(forKey: layer) {
            owners.removeObject(forKey: target)
        }
        targets.removeObject(forKey: layer)
    }

    public func render(_ updates: [LoomAnimationUpdate]) {
        guard !updates.isEmpty else { return }
        withoutActions {
            for update in updates {
                guard update.layer.isAttached, update.layer.presentation[update.property] == update.value,
                      let target = targets.object(forKey: update.layer) else { continue }
                switch update.property {
                case .positionX: target.position.x = CGFloat(update.value)
                case .positionY: target.position.y = CGFloat(update.value)
                case .opacity: target.opacity = Float(update.value)
                }
            }
        }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        body()
    }
}
