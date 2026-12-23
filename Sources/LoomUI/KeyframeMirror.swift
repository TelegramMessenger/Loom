import LoomCore

extension LoomView {
    @discardableResult
    public func mirrorKeyframes(of id: String, onto target: LoomKeyframeTarget, flipped: Bool = true, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)? = nil) -> Bool {
        LoomKeyframeMirrorRegistry.mirror(
            in: &keyframeMirrors,
            id: id,
            target: target,
            flipped: flipped,
            holdsLastFrame: holdsLastFrame,
            completesWhenCut: completesWhenCut,
            completion: completion,
            resolve: { element(id: $0)?.style.keyframes },
            maxDuration: renderer.limits.duration,
            maxRepeats: renderer.limits.repeats,
            maxBlur: Double(renderer.limits.blur)
        )
    }

    public func stopMirroringKeyframes(onto target: LoomKeyframeTarget) {
        LoomKeyframeMirrorRegistry.stop(in: &keyframeMirrors, onto: target)
    }

    public func forgetKeyframeMirrors() {
        LoomKeyframeMirrorRegistry.forgetAll(in: &keyframeMirrors)
    }

    func syncKeyframeMirrors() {
        LoomKeyframeMirrorRegistry.sync(
            in: &keyframeMirrors,
            resolve: { element(id: $0)?.style.keyframes },
            maxDuration: renderer.limits.duration,
            maxRepeats: renderer.limits.repeats,
            maxBlur: Double(renderer.limits.blur)
        )
    }
}
