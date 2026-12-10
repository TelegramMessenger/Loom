import LoomPlatform
import LoomGeometry
import LoomUICore

public struct LoomPointerEvent {
    public var location: CGPoint
    public var windowLocation: CGPoint
    public var nativeEvent: LoomInputEvent?
    var storedClickCount: Int?
    var storedModifiers: LoomModifierFlags?

    public init(location: CGPoint, windowLocation: CGPoint, clickCount: Int = 1, modifiers: LoomModifierFlags = []) {
        self.location = location
        self.windowLocation = windowLocation
        storedClickCount = clickCount
        storedModifiers = modifiers
    }

    public var clickCount: Int {
        get {
            if let storedClickCount { return storedClickCount }
            if let nativeEvent { return nativeEvent.clickCount }
            return 1
        }
        set { storedClickCount = newValue }
    }

    public var modifiers: LoomModifierFlags {
        get {
            if let storedModifiers { return storedModifiers }
            if let nativeEvent { return LoomModifierFlags(nativeEvent.modifierFlags) }
            return []
        }
        set { storedModifiers = newValue }
    }

    var platformEvent: PlatformPointerEvent? { nativeEvent }
}

public typealias PlatformPointerEvent = LoomInputEvent
