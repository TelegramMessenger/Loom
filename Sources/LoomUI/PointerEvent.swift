import LoomGeometry
import LoomUICore
#if canImport(AppKit)
import AppKit
#endif

public struct LoomPointerEvent {
    public var location: CGPoint
    public var windowLocation: CGPoint
    #if canImport(AppKit)
    public var nativeEvent: NSEvent?
    #endif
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
            #if canImport(AppKit)
            if let nativeEvent { return nativeEvent.clickCount }
            #endif
            return 1
        }
        set { storedClickCount = newValue }
    }

    public var modifiers: LoomModifierFlags {
        get {
            if let storedModifiers { return storedModifiers }
            #if canImport(AppKit)
            if let nativeEvent { return LoomModifierFlags(nativeEvent.modifierFlags) }
            #endif
            return []
        }
        set { storedModifiers = newValue }
    }

    var platformEvent: PlatformPointerEvent? {
        #if canImport(AppKit)
        nativeEvent
        #else
        self
        #endif
    }
}

#if canImport(AppKit)
public typealias PlatformPointerEvent = NSEvent
#else
public typealias PlatformPointerEvent = LoomPointerEvent
#endif
