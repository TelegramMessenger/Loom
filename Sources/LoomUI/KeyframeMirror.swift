import LoomCore

extension LoomView {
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
