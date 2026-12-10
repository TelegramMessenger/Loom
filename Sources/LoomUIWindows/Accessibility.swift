import Foundation
import LoomGeometry
import LoomGraphics
import LoomPlatform

final class LoomWindowAccessibility: LoomAccessibilityLink {
    private struct Node {
        let element: any LoomAccessible
        let parent: Int64
        let index: Int
        var children: [Int64] = []
    }

    private static let none: Int64 = -1
    private static let lifetime: TimeInterval = 0.25
    private static let watchLimit = 8

    private weak var window: LoomCoreWindow?
    private(set) var native: WindowAccessibility?
    private var nodes: [Int64: Node] = [:]
    private var roots: [Int64] = []
    private var built: TimeInterval?
    private var watched: [(id: Int64, state: LoomAccessibleState)] = []
    private var focusPending = false

    init(window: LoomCoreWindow, native owner: NativeWindow) {
        self.window = window
        native = WindowAccessibility(
            owner,
            { [weak self] id in self?.state(id).map(Self.native) ?? AccessibleState() },
            { [weak self] id, which in self?.text(id, which) ?? "" },
            { [weak self] id, direction in self?.navigate(id, direction) ?? Self.none },
            { [weak self] x, y in self?.hit(CGPoint(x: CGFloat(x), y: CGFloat(y))) ?? Self.none },
            { [weak self] id, action, number, text in self?.act(id, action, number, text) ?? false }
        )
    }

    var isListening: Bool { native != nil && WindowAccessibility.listening }

    func close() {
        try? native?.close()
        native = nil
        nodes = [:]
        roots = []
        watched = []
    }

    func structureChanged() {
        built = nil
        raise(0, .structure)
    }

    func focusChanged() {
        guard !focusPending, isListening else { return }
        focusPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            focusPending = false
            let id = focus
            if id > 0 { raise(id, .focus) }
        }
    }

    func contentChanged() {
        guard isListening else { return }
        for (index, entry) in watched.enumerated() {
            guard let state = nodes[entry.id]?.element.accessibleState, state != entry.state else { continue }
            watched[index].state = state
            let old = entry.state
            if state.label != old.label { raise(entry.id, .name) }
            if state.text != old.text, state.traits.contains(.hasText) { raise(entry.id, .text) }
            if state.number != old.number, state.traits.contains(.hasNumber) { raise(entry.id, .number) }
            let changed = state.traits.symmetricDifference(old.traits)
            if changed.contains(.on) { raise(entry.id, .toggle) }
            if changed.contains(.selected) { raise(entry.id, .selection) }
            if changed.contains(.enabled) { raise(entry.id, .enabled) }
        }
    }

    private func raise(_ id: Int64, _ event: AccessibleEvent) {
        if isListening { try? native?.raise(id, event) }
    }

    private func watch(_ id: Int64) {
        guard let state = nodes[id]?.element.accessibleState else { return }
        watched.removeAll { $0.id == id }
        watched.append((id, state))
        if watched.count > Self.watchLimit { watched.removeFirst() }
    }

    private func refresh() {
        let now = ProcessInfo.processInfo.systemUptime
        if let built, now - built < Self.lifetime { return }
        nodes.removeAll(keepingCapacity: true)
        roots = add(window?.contentView?.nodesForAccessibility ?? [], to: 0)
        built = ProcessInfo.processInfo.systemUptime
    }

    private func add(_ elements: [any LoomAccessible], to parent: Int64) -> [Int64] {
        var ids: [Int64] = []
        for element in elements {
            let id = element.accessibleID
            guard nodes[id] == nil, element.accessibleState != nil else { continue }
            nodes[id] = Node(element: element, parent: parent, index: ids.count)
            ids.append(id)
            let children = add(element.accessibleNodes, to: id)
            nodes[id]?.children = children
        }
        return ids
    }

    private func element(_ id: Int64) -> (any LoomAccessible)? {
        refresh()
        return nodes[id]?.element
    }

    private func state(_ id: Int64) -> LoomAccessibleState? {
        guard let state = element(id)?.accessibleState else { return nil }
        if watched.last?.id != id { watch(id) }
        return state
    }

    private func text(_ id: Int64, _ which: AccessibleText) -> String {
        guard let state = element(id)?.accessibleState else { return "" }
        switch which {
        case .name: return state.label
        case .value: return state.text
        case .help: return state.help
        case .identifier: return state.identifier
        default: return ""
        }
    }

    private var focus: Int64 {
        refresh()
        var view = window?.firstResponder as? LoomCoreView ?? window?.contentView
        while let current = view {
            if let accessible = current as? any LoomAccessibleView {
                guard let id = accessible.accessibleFocus?.accessibleID, nodes[id] != nil else { return Self.none }
                return id
            }
            view = current.superview
        }
        return Self.none
    }

    private func navigate(_ id: Int64, _ direction: AccessibleDirection) -> Int64 {
        refresh()
        if direction == .focus { return focus }
        if id == 0 {
            return (direction == .firstChild ? roots.first : direction == .lastChild ? roots.last : nil) ?? Self.none
        }
        guard let node = nodes[id] else { return Self.none }
        switch direction {
        case .parent: return node.parent
        case .firstChild: return node.children.first ?? Self.none
        case .lastChild: return node.children.last ?? Self.none
        default:
            let siblings = node.parent == 0 ? roots : nodes[node.parent]?.children ?? []
            let index = direction == .nextSibling ? node.index + 1 : node.index - 1
            return siblings.indices.contains(index) ? siblings[index] : Self.none
        }
    }

    private func hit(_ point: CGPoint) -> Int64 {
        refresh()
        guard let node = window?.contentView?.nodeForAccessibility(at: point), nodes[node.accessibleID] != nil else { return Self.none }
        return node.accessibleID
    }

    private func act(_ id: Int64, _ action: AccessibleAction, _ number: Double, _ text: String) -> Bool {
        guard let element = element(id), let traits = element.accessibleState?.traits else { return false }
        watch(id)
        switch action {
        case .press:
            guard !traits.isDisjoint(with: [.presses, .toggles]) else { return false }
            if traits.contains(.toggles) { return element.performAccessible(.press) }
            later(element, .press)
            return true
        case .showMenu:
            guard traits.contains(.hasMenu) else { return false }
            later(element, .showMenu)
            return true
        case .focus: return element.performAccessible(.focus)
        case .select: return traits.contains(.selects) && element.performAccessible(.select)
        case .reveal: return element.performAccessible(.reveal)
        case .setText: return traits.contains(.edits) && element.performAccessible(.setText(text))
        case .setNumber: return traits.contains(.adjusts) && element.performAccessible(.setNumber(number))
        case .scrollPages: return traits.contains(.scrolls) && element.performAccessible(.scrollPages(number))
        case .scrollTo: return traits.contains(.scrolls) && element.performAccessible(.scrollTo(number))
        default: return false
        }
    }

    private func later(_ element: any LoomAccessible, _ action: LoomAccessibleAction) {
        DispatchQueue.main.async { _ = element.performAccessible(action) }
    }

    private static func native(_ state: LoomAccessibleState) -> AccessibleState {
        AccessibleState(
            present: true,
            role: role(state.role),
            traits: state.traits.rawValue,
            x: Float(state.frame.minX),
            y: Float(state.frame.minY),
            width: Float(state.frame.width),
            height: Float(state.frame.height),
            number: state.number,
            minimum: state.minimum,
            maximum: state.maximum,
            step: state.step
        )
    }

    private static func role(_ role: LoomAccessibilityRole) -> AccessibleRole {
        switch role {
        case .button, .popUpButton, .menuButton: return .button
        case .checkBox: return .checkBox
        case .radioButton: return .radioButton
        case .link: return .link
        case .image: return .image
        case .slider, .incrementor: return .slider
        case .progressIndicator, .levelIndicator: return .progress
        case .textField, .textArea: return .edit
        case .staticText, .heading: return .text
        case .menu: return .menu
        case .menuItem: return .menuItem
        case .tabGroup: return .tab
        case .tab: return .tabItem
        case .scrollArea: return .pane
        default: return .group
        }
    }
}
