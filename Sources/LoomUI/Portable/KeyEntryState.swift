import Foundation
import LoomCore

struct LoomKeyEntryState {
    enum Key: Equatable {
        case moveFocus(forward: Bool)
        case send(Value)
        case interpret
        case ignored
    }

    enum Action: Equatable {
        case submit
        case moveFocus(forward: Bool)
        case send(Value)
        case pass
        case ignored
    }

    struct Change: Equatable {
        let text: Bool
        let selection: Bool
    }

    private static let tab: UInt16 = 48

    private(set) var entry = LoomKeyEntry()
    private(set) var locked = false
    private var label = ""
    private var spoken = ""

    var accessibilityLabel: String? { label.isEmpty ? nil : label }
    var accessibilityValueDescription: String? { spoken.isEmpty ? nil : spoken }
    var selectedRange: NSRange { entry.utf16Range(entry.selection) }
    var fullRange: NSRange { NSRange(location: 0, length: entry.text.utf16.count) }

    mutating func show(_ style: ElementStyle) -> Change {
        let next = LoomKeyEntry(text: style.text, markers: style.markers)
        let change = Change(text: next.text != entry.text, selection: next.selection != entry.selection)
        entry = next
        label = style.accessibilityLabel
        spoken = style.accessibilityValue.asString ?? ""
        locked = style.disabled
        return change
    }

    func key(_ code: UInt16, shift: Bool, busy: Bool) -> Key {
        if code == Self.tab { return .moveFocus(forward: !shift) }
        guard accepts(busy: busy) else { return .ignored }
        if let name = LoomKeyNames.navigation(code), name == "home" || name == "end" { return .send(LoomKeyEntry.command(name, shift: shift)) }
        return .interpret
    }

    func action(for binding: String, busy: Bool) -> Action {
        switch LoomKeyEntry.action(for: binding) {
        case .submit: return accepts(busy: busy) ? .submit : .ignored
        case let .moveFocus(forward): return .moveFocus(forward: forward)
        case .selectAll: return selectAll(busy: busy).map(Action.send) ?? .ignored
        case let .command(name, shift): return accepts(busy: busy) ? .send(LoomKeyEntry.command(name, shift: shift)) : .ignored
        case .pass: return .pass
        case .ignore: return .ignored
        }
    }

    func accepts(busy: Bool) -> Bool { !locked && !busy }

    func insert(_ text: String, busy: Bool) -> Value? {
        accepts(busy: busy) && !text.isEmpty ? LoomKeyEntry.text("insert", text) : nil
    }

    func selectAll(busy: Bool) -> Value? {
        accepts(busy: busy) ? LoomKeyEntry.command("selectAll") : nil
    }

    func cut(busy: Bool) -> Value? {
        accepts(busy: busy) && !entry.selected.isEmpty ? LoomKeyEntry.command("cut") : nil
    }

    func paste(busy: Bool, _ text: () -> String?) -> Value? {
        accepts(busy: busy) ? text().map { LoomKeyEntry.text("paste", $0) } : nil
    }

    func set(_ text: String, busy: Bool) -> Value? {
        accepts(busy: busy) ? LoomKeyEntry.text("set", text) : nil
    }

    func select(_ range: NSRange, busy: Bool) -> Value? {
        accepts(busy: busy) ? LoomKeyEntry.select(entry.characterRange(range)) : nil
    }

    func pointer(_ kind: String, at point: CGPoint, clicks: Int, shift: Bool, wasFocused: Bool, busy: Bool) -> Value? {
        accepts(busy: busy) ? LoomKeyEntry.pointer(kind, at: point, clicks: clicks, shift: shift, wasFocused: wasFocused) : nil
    }

    func validates(_ action: String?, busy: Bool, pasteboardHasText: () -> Bool) -> Bool {
        switch action {
        case "copy:": return !entry.selected.isEmpty
        case "cut:": return accepts(busy: busy) && !entry.selected.isEmpty
        case "paste:": return accepts(busy: busy) && pasteboardHasText()
        case "selectAll:": return accepts(busy: busy) && !entry.text.isEmpty
        default: return true
        }
    }

    func string(in range: NSRange) -> String {
        NSString(string: entry.text).substring(with: NSIntersectionRange(range, fullRange))
    }
}
