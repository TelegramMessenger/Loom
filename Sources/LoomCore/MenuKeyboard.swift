import Foundation

public struct LoomMenuKeyPress {
    let key: String?
    let characters: String
    let command: Bool
    let isRepeat: Bool
    let returnKey: LoomMenuNavigation.ReturnKey?
    let shortcut: String?

    public init(key: String?) {
        self.init(key: key, characters: "", command: false, isRepeat: false,
                  returnKey: LoomMenuNavigation.ReturnKey(control: false, option: false, shift: false, command: false), shortcut: nil)
    }

    package init(key: String?, characters: String, command: Bool, isRepeat: Bool, returnKey: LoomMenuNavigation.ReturnKey?, shortcut: String?) {
        self.key = key
        self.characters = characters
        self.command = command
        self.isRepeat = isRepeat
        self.returnKey = returnKey
        self.shortcut = shortcut
    }
}

public struct LoomMenuKeyboard {
    public enum Action: Equatable {
        case pass
        case consume
        case close
        case back(to: Int)
        case activate(Int)
        case shortcut(String)
        case search(Int?)
        case select(Int?)
    }

    private let submenus: Bool
    private var query = ""

    public init(submenus: Bool) {
        self.submenus = submenus
    }

    package mutating func endSearch() {
        query = ""
    }

    public mutating func press(_ press: LoomMenuKeyPress, entries: [LoomMenuEntry], selected: Int?, hovered: Int? = nil, parentRow: Int? = nil, rtl: Bool = false) -> Action {
        if submenus {
            if press.key == "escape" || press.key == (rtl ? "right" : "left") {
                if let parentRow {
                    query = ""
                    return .back(to: parentRow)
                }
            } else if press.key == "left" || press.key == "right" {
                guard let row = selected ?? hovered, entries.indices.contains(row), entries[row].hasSubmenu else { return .consume }
                query = ""
                return .activate(row)
            }
        }
        if press.key == "escape" { return .close }
        if press.key == "return" {
            return press.returnKey?.selection(in: entries, selected: selected, isRepeat: press.isRepeat).map(Action.activate) ?? .consume
        }
        if let shortcut = press.shortcut { return .shortcut(shortcut) }
        let typed = press.key == "space" && !query.isEmpty ? " " : LoomMenuNavigation.typed(press.characters)
        if !typed.isEmpty, !press.command {
            query += typed
            return .search(LoomMenuNavigation.search(entries, query: query, enabledOnly: submenus))
        }
        switch press.key {
        case "space":
            return press.command ? .pass : .consume
        case "up", "down":
            let current = selected ?? (submenus ? hovered : nil)
            return .select(LoomMenuNavigation.step(entries, from: current, forward: press.key == "down", wrap: submenus))
        default:
            return .pass
        }
    }
}
