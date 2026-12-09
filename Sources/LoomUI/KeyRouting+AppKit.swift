#if os(macOS)
import LoomPlatform

extension LoomView {
    static func fieldKeyName(_ selector: Selector, event: NSEvent?) -> String? {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): return "up"
        case #selector(NSResponder.moveDown(_:)): return "down"
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return "tab"
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): return "pageUp"
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): return "pageDown"
        case #selector(NSResponder.cancelOperation(_:)): return "escape"
        default: break
        }
        guard let event else { return nil }
        return event.keyCode == 53 ? "escape" : shortcutKeyName(event)
    }

    func ownKeyEvent(_ event: NSEvent?) -> NSEvent? {
        guard let event, event.type == .keyDown, let window, event.window === window else { return nil }
        return event
    }
}
#endif
