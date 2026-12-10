import LoomPlatform
import LoomUICore

public enum LoomKey: String, Sendable {
    case left, right, down, up
    case escape, `return`, tab, space, delete, forwardDelete
    case pageUp, pageDown, home, end
}

public struct LoomKeyEvent {
    public var key: LoomKey?
    public var charactersIgnoringModifiers: String
    public var keyCode: UInt16
    public var modifiers: LoomModifierFlags
    public var isRepeat: Bool
    public var nativeEvent: LoomInputEvent?

    public init(key: LoomKey?, charactersIgnoringModifiers: String, keyCode: UInt16, modifiers: LoomModifierFlags = [], isRepeat: Bool = false) {
        self.key = key
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}
