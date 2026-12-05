import LoomPlatform
import LoomCore

extension LoomView {
    var isInactiveForPause: Bool {
        guard pausesWhenInactive, let window else { return false }
        return !window.isKeyWindow
    }

    func syncInactivePause() {
        let pause = isInactiveForPause
        guard pause else {
            if inactivePaused { resetInactivePause() }
            return
        }
        if let id = inactivePauseRootId {
            inactivePaused = true
            if let root = element(id: id) { pauseRepeating(in: root) }
        } else if inactivePaused {
            pauseCreatedLayers()
        } else {
            inactivePaused = true
            renderer.collectsCreated = true
            pauseRepeatingLayers()
        }
    }

    func resetInactivePause() {
        inactivePaused = false
        renderer.collectsCreated = false
        renderer.createdSincePause.removeAll()
        for layer in inactivePausedLayers.allObjects { LoomLayerPause.resume(layer) }
        inactivePausedLayers.removeAllObjects()
    }

    private func pauseCreatedLayers() {
        guard !renderer.createdSincePause.isEmpty else { return }
        let created = renderer.createdSincePause
        renderer.createdSincePause.removeAll(keepingCapacity: true)
        for layer in created where layer.owner != nil && layer.superlayer != nil { pauseRepeating(in: layer) }
    }

    private func pauseRepeatingLayers() {
        var roots: [LoomCALayer] = [content]
        if let raised = raisedView?.content { roots.append(raised) }
        if let below = belowView?.content { roots.append(below) }
        for container in mediaContainers.values {
            if let raised = container.document.raised?.content { roots.append(raised) }
        }
        for root in roots { pauseRepeating(in: root) }
    }

    private func pauseRepeating(in element: Element) {
        if let layer = element.renderObject as? LoomCALayer {
            pauseRepeating(in: layer)
        } else {
            for child in element.children { pauseRepeating(in: child) }
        }
    }

    private func pauseRepeating(in layer: LoomCALayer) {
        if layer.speed == 0, inactivePausedLayers.contains(layer) { return }
        if layer.speed != 0, LoomLayerPause.repeatsForever(layer) {
            LoomLayerPause.pause(layer)
            inactivePausedLayers.add(layer)
            return
        }
        for sub in layer.sublayers ?? [] { pauseRepeating(in: sub) }
        if let mask = layer.mask { pauseRepeating(in: mask) }
    }
}
