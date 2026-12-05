import LoomPlatform
import LoomUICore

extension LoomPaging {
    static func fingerDelta(_ event: LoomInputEvent) -> CGFloat {
        LoomNavigationView.isScrollInverted ? event.scrollingDeltaX : -event.scrollingDeltaX
    }

    mutating func handle(_ event: LoomInputEvent, canBegin: (CGFloat) -> Bool) -> (consumed: Bool, step: Step) {
        let input = Input(
            phase: ScrollGestureVelocityModel.Phase(rawValue: event.phase.rawValue),
            momentumPhase: ScrollGestureVelocityModel.Phase(rawValue: event.momentumPhase.rawValue),
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            timestamp: event.timestamp
        )
        return handle(input, fingerDelta: { LoomPaging.fingerDelta(event) }, canBegin: canBegin)
    }
}
