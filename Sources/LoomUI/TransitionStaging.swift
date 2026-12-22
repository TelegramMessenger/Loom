import AppKit
import LoomCore

extension Renderer {
    static func idPrefix(_ id: String) -> String {
        guard let cut = id.lastIndex(where: { $0 == "_" || $0 == "-" }) else { return id }
        return String(id[..<cut])
    }

    func appearOffset(_ e: Element, _ l: LoomLayer, side: LoomTransition.Side, duration: Double, timing: CAMediaTimingFunction) {
        guard let offset = side.offset, offset != .zero else { return }
        let spring = side.curve == .spring
        let move: CAAnimation
        if !spring, side.duration == nil, let curve = e.style.animationCurve {
            move = curve.animation(keyPath: "position", from: NSValue(point: offset), to: NSValue(point: .zero), additive: true)
        } else {
            move = LoomSlide.position(from: offset, to: .zero, spring: spring, duration: duration, timing: timing)
        }
        l.add(move, forKey: "appearOffset")
    }

    func noteSinkingExit(_ l: LoomLayer, side: LoomTransition.Side, owner: Element) {
        guard side.sinksBelowSiblings else { return }
        pendingSinks.append((l, Renderer.idPrefix(owner.style.id)))
    }

    func sinkRetiringLayers() {
        let sinks = pendingSinks
        pendingSinks.removeAll()
        for (layer, prefix) in sinks {
            guard let host = layer.superlayer, let sublayers = host.sublayers else { continue }
            let lowest = sublayers.first { candidate in
                guard candidate !== layer, let live = candidate as? LoomLayer, let owner = live.owner else { return false }
                return prefix.isEmpty || owner.style.id.hasPrefix(prefix)
            }
            guard let lowest, let target = sublayers.firstIndex(where: { $0 === lowest }),
                  let current = sublayers.firstIndex(where: { $0 === layer }), current > target else { continue }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.insertSublayer(layer, below: lowest)
            CATransaction.commit()
        }
    }
}
