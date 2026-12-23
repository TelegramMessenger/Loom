public enum LoomFieldCommand: Equatable {
    case cancel, deleteBackward, submit

    package init?(_ name: String) {
        switch name {
        case "cancelOperation:": self = .cancel
        case "deleteBackward:": self = .deleteBackward
        case "insertNewline:": self = .submit
        default: return nil
        }
    }

    package static func keyName(_ name: String) -> String? {
        switch name {
        case "moveUp:": return "up"
        case "moveDown:": return "down"
        case "insertTab:", "insertBacktab:": return "tab"
        case "scrollPageUp:", "pageUp:": return "pageUp"
        case "scrollPageDown:", "pageDown:": return "pageDown"
        case "cancelOperation:": return "escape"
        default: return nil
        }
    }
}
