import LoomPlatform
import LoomCore

extension LoomView {
    public static func keyName(_ event: LoomInputEvent) -> String? {
        keyName(LoomKeyEvent(event))
    }

    public static func keyName(_ event: LoomKeyEvent) -> String? {
        guard let key = event.key, key != .tab else { return nil }
        return key.rawValue
    }

    public static func keyModifiers(_ flags: LoomInputEvent.ModifierFlags) -> Value {
        keyModifiers(LoomModifierFlags(flags))
    }

    public static func keyModifiers(_ flags: LoomModifierFlags) -> Value {
        var list: [Value] = []
        if flags.contains(.shift) { list.append("shift") }
        if flags.contains(.command) { list.append("cmd") }
        if flags.contains(.option) { list.append("option") }
        if flags.contains(.control) { list.append("ctrl") }
        return .list(list)
    }

    public static func shortcutKeyName(_ event: LoomInputEvent) -> String? {
        shortcutKeyName(LoomKeyEvent(event))
    }

    public static func shortcutKeyName(_ event: LoomKeyEvent) -> String? {
        if event.key == .tab { return "tab" }
        let characters = event.charactersIgnoringModifiers.lowercased()
        guard !event.modifiers.isDisjoint(with: [.control, .command]), characters.count == 1, let scalar = characters.unicodeScalars.first,
              ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) else { return nil }
        return characters
    }

    func focusTakesKey(_ name: String) -> Bool {
        guard let e = focused else { return false }
        switch name {
        case "space", "return", "escape": return true
        case "left", "right": return e.kind == .slider
        default: return false
        }
    }
}
