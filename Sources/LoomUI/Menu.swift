#if canImport(AppKit)
import AppKit
#endif
#if canImport(QuartzCore)
import QuartzCore
#endif
import LoomPlatform
import LoomCore
import LoomGeometry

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
}

struct LoomMenuBubbleSpring {
    let omega: Double
    let damping: Double

    static let open = LoomMenuBubbleSpring(omega: 24.5, damping: 0.84)

    func remaining(at time: Double) -> CGFloat {
        if damping < 1 {
            let dampedOmega = omega * (1 - damping * damping).squareRoot()
            return CGFloat(exp(-damping * omega * time) * (cos(dampedOmega * time) + damping * omega / dampedOmega * sin(dampedOmega * time)))
        }
        return CGFloat((1 + omega * time) * exp(-omega * time))
    }

    var settlingTime: Double {
        let step = 1.0 / 120.0
        let maximum = 0.7
        var time = maximum
        while time > 0, abs(remaining(at: time)) <= 0.002 {
            time -= step
        }
        return min(maximum, max(0.2, time + step))
    }
}

func loomMenuSmoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    guard edge1 > edge0 else { return x < edge0 ? 0 : 1 }
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

public enum LoomMenuLayout {
    public static let minWidth: CGFloat = 100
    public static let clickMaxHeight: CGFloat = 600
    public static let hoverMaxHeight: CGFloat = 288

    public static func naturalSize(_ view: LoomView) -> CGSize {
        view.updateNow()
        return view.layoutEngine.size(view.runtime.root, CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
    }

    public static func measure(_ view: LoomView, maxHeight: CGFloat, screenHeight: CGFloat) -> CGSize {
        let natural = naturalSize(view)
        let limit = min(maxHeight, screenHeight - 200)
        if let scrolls = view.runtime.value(of: "scrolls"), scrolls.isTruthy != (natural.height > limit) {
            view.runtime.set("scrolls", .bool(natural.height > limit))
        }
        let size = CGSize(width: max(minWidth, natural.width), height: min(natural.height, limit))
        view.frame = CGRect(origin: .zero, size: size)
        view.updateNow()
        return size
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

    static func returnKeySelection(_ entries: [LoomMenuEntry], selected: Int?, event: LoomInputEvent) -> Int? {
        guard event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76 else { return nil }
        if let row = returnKeyEquivalent(entries, for: event) { return event.isARepeat ? nil : row }
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
              let selected, entries.indices.contains(selected), entries[selected].selectable, entries[selected].enabled else { return nil }
        return selected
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

    static func pointerRows(in content: LoomView, entries: [LoomMenuEntry], at point: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        var elements: [String: Element] = [:]
        func collect(_ element: Element) {
            let id = element.style.id
            if id.hasPrefix("menu."), elements[id] == nil { elements[id] = element }
            for child in element.children where element.hostsChosenAlternative(child) {
                collect(child)
            }
        }
        collect(content.runtime.root)

        var hovered: Int?
        var highlighted: Int?
        for index in entries.indices where entries[index].selectable {
            guard let element = elements["menu.\(index)"] else { continue }
            let rect = content.rect(of: element)
            if hovered == nil, rect.contains(point) { hovered = index }
            if includingHighlight, highlighted == nil, rect.insetBy(dx: 5, dy: 1).contains(point) {
                highlighted = index
            }
            if hovered != nil, !includingHighlight || highlighted != nil { break }
        }
        return (hovered, highlighted)
    }
}
