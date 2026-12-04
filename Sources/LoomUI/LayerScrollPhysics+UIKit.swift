#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomLayerScrollMotion {
    func releaseTargetPlan(_ e: Element, _ layer: ScrollLayer, at time: CFTimeInterval, from offset: CGFloat, seed: CGFloat) -> LoomGlidePlan? {
        guard let view, let resolveTarget = view.targetForScrollRelease else { return nil }
        let velocity = view.touchScrollReleaseVelocityY.flatMap { $0.isFinite ? $0 : nil } ?? seed
        let projected = glidePlan(e, layer, at: time, from: offset, velocity: velocity)
        guard let target = resolveTarget(e, velocity, projected.rest), target.isFinite else { return nil }
        return projected.settling(at: target)
    }
}

extension LoomInputEvent {
    var loomTrackpadSample: ScrollGestureVelocityModel.Event {
        ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(scrollingDeltaX),
            acceleratedDeltaY: Double(scrollingDeltaY),
            timestamp: timestamp,
            phase: ScrollGestureVelocityModel.Phase(rawValue: phase.rawValue),
            momentumPhase: ScrollGestureVelocityModel.Phase(rawValue: momentumPhase.rawValue)
        )
    }
}
#endif
