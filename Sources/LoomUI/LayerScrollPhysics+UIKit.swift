#if os(iOS)
import LoomPlatform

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
