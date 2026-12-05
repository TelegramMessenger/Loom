import LoomGeometry
import LoomUICore
#if canImport(AppKit)
import AppKit
#endif

public struct LoomScrollEvent {
    public var deltaX: CGFloat
    public var deltaY: CGFloat
    public var hasPreciseDeltas: Bool
    public var phase: LoomInputPhase
    public var momentumPhase: LoomInputPhase
    public var modifiers: LoomModifierFlags
    public var timestamp: TimeInterval
    public var unacceleratedDeltaX: Double
    public var unacceleratedDeltaY: Double
    public var scrollCount: Int
    #if canImport(AppKit)
    public var nativeEvent: NSEvent?
    #endif

    public init(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseDeltas: Bool,
        phase: LoomInputPhase = [],
        momentumPhase: LoomInputPhase = [],
        modifiers: LoomModifierFlags = [],
        timestamp: TimeInterval,
        unacceleratedDeltaX: Double? = nil,
        unacceleratedDeltaY: Double? = nil,
        scrollCount: Int = 0
    ) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.hasPreciseDeltas = hasPreciseDeltas
        self.phase = phase
        self.momentumPhase = momentumPhase
        self.modifiers = modifiers
        self.timestamp = timestamp
        self.unacceleratedDeltaX = unacceleratedDeltaX ?? Double(deltaX)
        self.unacceleratedDeltaY = unacceleratedDeltaY ?? Double(deltaY)
        self.scrollCount = scrollCount
    }

    var trackpadSample: ScrollGestureVelocityModel.Event {
        ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(deltaX),
            acceleratedDeltaY: Double(deltaY),
            unacceleratedDeltaX: unacceleratedDeltaX,
            unacceleratedDeltaY: unacceleratedDeltaY,
            timestamp: timestamp,
            phase: phase,
            momentumPhase: momentumPhase,
            scrollCount: scrollCount
        )
    }

    var pagingInput: LoomPaging.Input {
        LoomPaging.Input(phase: phase, momentumPhase: momentumPhase, deltaX: deltaX, deltaY: deltaY, timestamp: timestamp)
    }

    var platformEvent: PlatformScrollEvent? {
        #if canImport(AppKit)
        nativeEvent
        #else
        self
        #endif
    }
}

#if canImport(AppKit)
public typealias PlatformScrollEvent = NSEvent
#else
public typealias PlatformScrollEvent = LoomScrollEvent
#endif
