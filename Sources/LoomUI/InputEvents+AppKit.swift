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

extension LoomPointerEvent {
    public init(_ event: NSEvent, in view: NSView) {
        let windowLocation = event.locationInWindow
        self.init(location: view.convert(windowLocation, from: nil), windowLocation: windowLocation)
        storedClickCount = nil
        storedModifiers = nil
        nativeEvent = event
    }
}

extension LoomScrollEvent {
    public init(_ event: NSEvent) {
        self.init(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            phase: LoomInputPhase(event.phase),
            momentumPhase: LoomInputPhase(event.momentumPhase),
            modifiers: LoomModifierFlags(event.modifierFlags),
            timestamp: event.timestamp
        )
        storedUnaccelerated = nil
        nativeEvent = event
    }
}
#endif
