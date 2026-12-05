#if canImport(AppKit)
import AppKit

extension LoomInputPhase {
    public init(_ phase: NSEvent.Phase) {
        self.init(rawValue: phase.rawValue)
    }
}

extension LoomModifierFlags {
    public init(_ flags: NSEvent.ModifierFlags) {
        self.init(rawValue: flags.rawValue)
    }
}

extension LoomScrollEvent {
    public init(_ event: NSEvent) {
        let phase = LoomInputPhase(event.phase), momentum = LoomInputPhase(event.momentumPhase)
        var unacceleratedX: Double?, unacceleratedY: Double?, count = 0
        if !phase.isEmpty || !momentum.isEmpty, let source = event.cgEvent {
            unacceleratedX = Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            unacceleratedY = Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            count = Int(source.getIntegerValueField(.scrollWheelEventScrollCount))
        }
        self.init(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            phase: phase,
            momentumPhase: momentum,
            modifiers: LoomModifierFlags(event.modifierFlags),
            timestamp: event.timestamp,
            unacceleratedDeltaX: unacceleratedX,
            unacceleratedDeltaY: unacceleratedY,
            scrollCount: count
        )
        nativeEvent = event
    }
}
#endif
