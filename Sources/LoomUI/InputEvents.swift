import LoomPlatform
import LoomGeometry
import LoomUICore

extension LoomInputPhase {
    public init(_ phase: LoomInputEvent.Phase) {
        self.init(rawValue: phase.rawValue)
    }
}

extension LoomModifierFlags {
    public init(_ flags: LoomInputEvent.ModifierFlags) {
        self.init(rawValue: flags.rawValue)
    }
}

extension LoomKey {
    public init?(macKeyCode code: UInt16) {
        switch code {
        case 123: self = .left
        case 124: self = .right
        case 125: self = .down
        case 126: self = .up
        case 53: self = .escape
        case 36, 76: self = .return
        case 48: self = .tab
        case 49: self = .space
        case 51: self = .delete
        case 117: self = .forwardDelete
        case 116: self = .pageUp
        case 121: self = .pageDown
        case 115: self = .home
        case 119: self = .end
        default: return nil
        }
    }
}

extension LoomKeyEvent {
    public init(_ event: LoomInputEvent) {
        self.init(
            key: LoomKey(macKeyCode: event.keyCode),
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            keyCode: event.keyCode,
            modifiers: LoomModifierFlags(event.modifierFlags),
            isRepeat: event.isARepeat
        )
        nativeEvent = event
    }
}

extension LoomPointerEvent {
    public init(_ event: LoomInputEvent, in view: LoomPlatformView) {
        let windowLocation = event.locationInWindow
        self.init(location: view.convert(windowLocation, from: nil), windowLocation: windowLocation)
        storedClickCount = nil
        storedModifiers = nil
        nativeEvent = event
    }
}

extension LoomScrollEvent {
    public init(_ event: LoomInputEvent) {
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
