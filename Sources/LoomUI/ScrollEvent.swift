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
    #if canImport(AppKit)
    public var nativeEvent: NSEvent?
    #endif
    var storedUnaccelerated: Unaccelerated?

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
        storedUnaccelerated = Unaccelerated(
            x: unacceleratedDeltaX ?? Double(deltaX),
            y: unacceleratedDeltaY ?? Double(deltaY),
            scrollCount: scrollCount
        )
    }

    struct Unaccelerated {
        var x: Double
        var y: Double
        var scrollCount: Int
    }

    var unaccelerated: Unaccelerated {
        if let storedUnaccelerated { return storedUnaccelerated }
        #if canImport(AppKit)
        if let source = nativeEvent?.cgEvent {
            return Unaccelerated(
                x: Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)),
                y: Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)),
                scrollCount: Int(source.getIntegerValueField(.scrollWheelEventScrollCount))
            )
        }
        #endif
        return Unaccelerated(x: Double(deltaX), y: Double(deltaY), scrollCount: 0)
    }

    public var unacceleratedDeltaX: Double { unaccelerated.x }
    public var unacceleratedDeltaY: Double { unaccelerated.y }
    public var scrollCount: Int { unaccelerated.scrollCount }

    var trackpadSample: ScrollGestureVelocityModel.Event {
        let u = unaccelerated
        return ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(deltaX),
            acceleratedDeltaY: Double(deltaY),
            unacceleratedDeltaX: u.x,
            unacceleratedDeltaY: u.y,
            timestamp: timestamp,
            phase: phase,
            momentumPhase: momentumPhase,
            scrollCount: u.scrollCount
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
