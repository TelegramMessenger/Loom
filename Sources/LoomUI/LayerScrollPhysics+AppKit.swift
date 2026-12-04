#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomLayerScrollMotion {
    func touchGestureStep(_ e: Element, _ state: State, phase: LoomInputEvent.Phase) -> Bool { false }

    func resetTouchTracking(_ state: State?) {}

    func noteTouchGlideProgress(_ e: Element, plan: LoomGlidePlan, at time: CFTimeInterval) {}

    func refreshTouchGlideEdges(_ e: Element, at time: CFTimeInterval) {}

    func releaseTargetPlan(_ e: Element, _ layer: ScrollLayer, at time: CFTimeInterval, from offset: CGFloat, seed: CGFloat) -> LoomGlidePlan? {
        nil
    }
}

extension LoomInputEvent {
    var loomTrackpadSample: ScrollGestureVelocityModel.Event {
        let source = cgEvent
        let unacceleratedX = source.map { Double($0.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) } ?? Double(scrollingDeltaX)
        let unacceleratedY = source.map { Double($0.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) } ?? Double(scrollingDeltaY)
        let count = source.map { Int($0.getIntegerValueField(.scrollWheelEventScrollCount)) } ?? 0
        return ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(scrollingDeltaX),
            acceleratedDeltaY: Double(scrollingDeltaY),
            unacceleratedDeltaX: unacceleratedX,
            unacceleratedDeltaY: unacceleratedY,
            timestamp: timestamp,
            phase: ScrollGestureVelocityModel.Phase(rawValue: phase.rawValue),
            momentumPhase: ScrollGestureVelocityModel.Phase(rawValue: momentumPhase.rawValue),
            scrollCount: count
        )
    }
}
#endif
