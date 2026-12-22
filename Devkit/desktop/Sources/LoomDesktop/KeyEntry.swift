import Foundation
import LoomCore

struct KeyEntry {
    let text: String
    let selection: Range<Int>

    init(_ e: Element) {
        text = e.style.text
        let ends = e.style.markers.asList ?? [], count = text.count
        let first = ends.first?.asInt ?? 0, last = ends.first?.asInt == nil || ends.count < 2 ? first : ends[1].asInt ?? first
        func clamp(_ offset: Int) -> Int { min(max(0, offset), count) }
        selection = clamp(min(first, last))..<clamp(max(first, last))
    }

    static func holds(_ e: Element) -> Bool { e.kind == .keyEntry }

    var selected: String { String(text.dropFirst(selection.lowerBound).prefix(selection.count)) }

    static func command(_ key: String, modifiers: UInt32) -> Value? {
        let far = modifiers & (4 | 16) != 0, extends = modifiers & 1 != 0
        switch key {
        case "backspace": return command(far ? "deleteToStart" : "deleteBackward")
        case "delete": return command(far ? "deleteToEnd" : "deleteForward")
        case "left": return command(far ? "home" : "left", shift: extends)
        case "right": return command(far ? "end" : "right", shift: extends)
        case "home", "up": return command("home", shift: extends)
        case "end", "down": return command("end", shift: extends)
        case "a": return command("selectAll")
        default: return nil
        }
    }

    static func command(_ name: String, shift: Bool = false) -> Value { ["kind": "command", "name": .string(name), "shift": .bool(shift)] }

    static func text(_ kind: String, _ text: String) -> Value { ["kind": .string(kind), "text": .string(text)] }

    static func focus(_ focused: Bool) -> Value { ["kind": "focus", "focused": .bool(focused)] }

    static func pointer(_ kind: String, at p: CGPoint, clicks: Int, modifiers: UInt32, wasFocused: Bool) -> Value {
        ["kind": .string(kind), "x": .double(Double(p.x)), "y": .double(Double(p.y)), "clicks": .int(clicks), "shift": .bool(modifiers & 1 != 0), "wasFocused": .bool(wasFocused)]
    }
}
