#if !os(macOS)
#if canImport(UIKit)
import UIKit
#else
import Foundation
import LoomGeometry
#endif

public final class LoomInputEvent {
    public enum EventType: Equatable {
        case leftMouseDown
        case leftMouseDragged
        case leftMouseUp
        case rightMouseDown
        case scrollWheel
        case magnify
        case rotate
        case keyDown
        case keyUp
        case mouseMoved
        case mouseExited
    }

    public struct ModifierFlags: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = ModifierFlags(rawValue: 1 << 16)
        public static let shift = ModifierFlags(rawValue: 1 << 17)
        public static let control = ModifierFlags(rawValue: 1 << 18)
        public static let option = ModifierFlags(rawValue: 1 << 19)
        public static let command = ModifierFlags(rawValue: 1 << 20)
        public static let numericPad = ModifierFlags(rawValue: 1 << 21)
        public static let function = ModifierFlags(rawValue: 1 << 23)
        public static let deviceIndependentFlagsMask = ModifierFlags(rawValue: 0xffff0000)

        #if canImport(UIKit)
        public init(_ flags: UIKeyModifierFlags) {
            var result: ModifierFlags = []
            if flags.contains(.alphaShift) { result.insert(.capsLock) }
            if flags.contains(.shift) { result.insert(.shift) }
            if flags.contains(.control) { result.insert(.control) }
            if flags.contains(.alternate) { result.insert(.option) }
            if flags.contains(.command) { result.insert(.command) }
            if flags.contains(.numericPad) { result.insert(.numericPad) }
            self = result
        }
        #endif
    }

    public struct Phase: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let began = Phase(rawValue: 1 << 0)
        public static let stationary = Phase(rawValue: 1 << 1)
        public static let changed = Phase(rawValue: 1 << 2)
        public static let ended = Phase(rawValue: 1 << 3)
        public static let cancelled = Phase(rawValue: 1 << 4)
        public static let mayBegin = Phase(rawValue: 1 << 5)
    }

    public let type: EventType
    public let locationInWindow: CGPoint
    public let timestamp: TimeInterval
    public weak var window: LoomWindow?
    public var clickCount: Int
    public var modifierFlags: ModifierFlags
    public var keyCode: UInt16
    public var characters: String?
    public var charactersIgnoringModifiers: String?
    public var isARepeat: Bool
    public var phase: Phase
    public var momentumPhase: Phase
    public var scrollingDeltaX: CGFloat
    public var scrollingDeltaY: CGFloat
    public var hasPreciseScrollingDeltas: Bool
    public var magnification: CGFloat
    public var rotation: Float
    public var eventNumber: Int
    public var deltaX: CGFloat = 0
    public var deltaY: CGFloat = 0

    public init(type: EventType, locationInWindow: CGPoint, timestamp: TimeInterval, window: LoomWindow?, clickCount: Int = 1, modifierFlags: ModifierFlags = [], keyCode: UInt16 = 0, characters: String? = nil, charactersIgnoringModifiers: String? = nil, isARepeat: Bool = false, phase: Phase = [], momentumPhase: Phase = [], scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0, hasPreciseScrollingDeltas: Bool = true, magnification: CGFloat = 0, rotation: Float = 0, eventNumber: Int = 0) {
        self.type = type
        self.locationInWindow = locationInWindow
        self.timestamp = timestamp
        self.window = window
        self.clickCount = clickCount
        self.modifierFlags = modifierFlags
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.isARepeat = isARepeat
        self.phase = phase
        self.momentumPhase = momentumPhase
        self.scrollingDeltaX = scrollingDeltaX
        self.scrollingDeltaY = scrollingDeltaY
        self.hasPreciseScrollingDeltas = hasPreciseScrollingDeltas
        self.magnification = magnification
        self.rotation = rotation
        self.eventNumber = eventNumber
    }
}
#endif
