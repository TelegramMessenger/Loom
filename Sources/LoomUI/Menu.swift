import LoomPlatform
import LoomCore

public struct LoomMenuEntry {
    public var title: String
    public var enabled: Bool
    public var separator: Bool
    public var key: String
    public var submenu: [LoomMenuEntry]
    public var data: Value
    public var hovers: Bool
    public var source: AnyObject?
    public var inert = false
    public var picksWithSubmenu = false
    public var loadSubmenu: ((@escaping ([LoomMenuEntry]) -> Void) -> Void)?

    public init(title: String, enabled: Bool = true, separator: Bool = false, key: String = "", submenu: [LoomMenuEntry] = [], data: Value = .null, hovers: Bool = false, source: AnyObject? = nil, loadSubmenu: ((@escaping ([LoomMenuEntry]) -> Void) -> Void)? = nil) {
        self.title = title
        self.enabled = enabled
        self.separator = separator
        self.key = key
        self.submenu = submenu
        self.data = data
        self.hovers = hovers
        self.source = source
        self.loadSubmenu = loadSubmenu
    }

    public var selectable: Bool { !separator && !inert }

    public var hasSubmenu: Bool { !submenu.isEmpty || loadSubmenu != nil }

    public var searchable: String {
        String(String.UnicodeScalarView(title.lowercased().unicodeScalars.filter { !$0.properties.isEmojiPresentation })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func purify(_ entries: [LoomMenuEntry]) -> [LoomMenuEntry] {
        var result: [LoomMenuEntry] = []
        result.reserveCapacity(entries.count)
        for entry in entries {
            if entry.separator, result.last?.separator ?? true { continue }
            result.append(entry)
        }
        if result.last?.separator == true { result.removeLast() }
        return result
    }

    static func replaceSubmenu(_ list: inout [LoomMenuEntry], source: AnyObject, with entries: [LoomMenuEntry]) -> Bool {
        var found = false
        for index in list.indices {
            if list[index].source === source {
                list[index].submenu = entries
                found = true
            } else if !list[index].submenu.isEmpty, replaceSubmenu(&list[index].submenu, source: source, with: entries) {
                found = true
            }
        }
        return found
    }
}

public enum LoomMenuNavigation {
    public static func next(_ entries: [LoomMenuEntry], from selected: Int?) -> Int? {
        guard let selected else { return entries.firstIndex(where: { $0.selectable }) }
        var i = selected + 1
        while i < entries.count {
            if entries[i].selectable { return i }
            i += 1
        }
        return selected
    }

    public static func previous(_ entries: [LoomMenuEntry], from selected: Int?) -> Int? {
        guard let selected else { return entries.lastIndex(where: { $0.selectable }) }
        var i = selected - 1
        while i >= 0 {
            if entries[i].selectable { return i }
            i -= 1
        }
        return selected
    }

    public static func search(_ entries: [LoomMenuEntry], query: String) -> Int? {
        let query = query.lowercased()
        return entries.firstIndex(where: { $0.selectable && $0.searchable.hasPrefix(query) })
    }

    public static func keyEquivalent(_ entries: [LoomMenuEntry], key: String) -> Int? {
        entries.lastIndex(where: { $0.selectable && $0.key == key })
    }

    public static func keyEquivalent(for event: LoomInputEvent) -> String? {
        guard event.modifierFlags.contains(.command) else { return nil }
        switch event.keyCode {
        case 1: return "⌘S"
        case 8: return "⌘C"
        case 15: return "⌘R"
        case 14: return "⌘E"
        default: return nil
        }
    }

    public static func typed(_ event: LoomInputEvent) -> String {
        (event.characters ?? "").trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }
}

extension LoomMenuPresenter {
    struct Weak {
        weak var presenter: LoomMenuPresenter?
    }

    static var shown: [Weak] = []

    public static var isShown: Bool {
        isShown(excluding: [])
    }

    public static func isShown(excluding names: [String]) -> Bool {
        shown.contains { item in
            guard let presenter = item.presenter, !presenter.isClosed else { return false }
            return presenter.name.map { !names.contains($0) } ?? true
        }
    }

    public static func closeAll() {
        for item in shown { item.presenter?.close() }
        shown.removeAll { $0.presenter == nil || $0.presenter?.isClosed == true }
    }

    public func closeAll() {
        LoomMenuPresenter.closeAll()
        close()
    }

    func registerShown() {
        LoomMenuPresenter.shown.removeAll { $0.presenter == nil || $0.presenter?.isClosed == true }
        LoomMenuPresenter.shown.append(Weak(presenter: self))
    }

    func releaseMorphOwner() {
        guard let owner = morphOwner else { return }
        DispatchQueue.main.async { [weak owner] in
            if let owner { LoomModalMorphContext.clearOwner(owner) }
        }
    }
}
