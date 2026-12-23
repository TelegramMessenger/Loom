import LoomCore

extension LoomView: LoomPaintedHitHost {}

extension LoomView: LoomHitRoutingHost {
    func passesHits(_ id: ObjectIdentifier, _ policy: LoomNativeHitPolicy, isHitItself: Bool, clippedAt local: CGPoint?) -> Bool {
        policy.passes(isHitItself: isHitItself, isClipped: local.map { clippedAway(id, at: $0) } == true)
    }

    private func clippedAway(_ id: ObjectIdentifier, at local: CGPoint) -> Bool {
        guard let owners = clipOwners[id], let e = renderer.controls[id] else { return false }
        return LoomHitClip.cuts(local, off: e, owners: owners, frame: renderer.layerFrameInRoot)
    }

    public func takesClick(at p: CGPoint) -> Bool {
        if let background = content.backgroundColor, background.alpha > 0 { return true }
        return hit(runtime.root, p) { LoomView.stopsClick($0, interactive: isInteractive) } != nil
    }
}
