import Foundation
import LoomCore

extension LoomView {
    @discardableResult
    public func mirrorKeyframes(of id: String, onto target: LoomKeyframeTarget, flipped: Bool = true, holdsLastFrame: Bool = false, completesWhenCut: Bool = false, completion: (() -> Void)? = nil) -> Bool {
        let limits = LoomLimits.of(trust)
        return LoomKeyframeMirrorRegistry.mirror(in: &keyframeMirrors, id: id, target: target, flipped: flipped, holdsLastFrame: holdsLastFrame, completesWhenCut: completesWhenCut, completion: completion,
                                                 resolve: { element(id: $0)?.style.keyframes }, maxDuration: limits.duration, maxRepeats: limits.repeats, maxBlur: Double(limits.blur))
    }

    public func stopMirroringKeyframes(onto target: LoomKeyframeTarget) { LoomKeyframeMirrorRegistry.stop(in: &keyframeMirrors, onto: target) }

    public func forgetKeyframeMirrors() { LoomKeyframeMirrorRegistry.forgetAll(in: &keyframeMirrors) }

    func syncKeyframeMirrors() {
        guard !keyframeMirrors.isEmpty else { return }
        let limits = LoomLimits.of(trust)
        LoomKeyframeMirrorRegistry.sync(in: &keyframeMirrors, resolve: { element(id: $0)?.style.keyframes }, maxDuration: limits.duration, maxRepeats: limits.repeats, maxBlur: Double(limits.blur))
    }
}
