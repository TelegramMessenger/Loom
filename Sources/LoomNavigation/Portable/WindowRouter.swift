import Foundation
import LoomCore

public enum HandlerPriority: Int, Comparable {
    case gesture = -1, low = 0, medium = 1, high = 2, modal = 3, supreme = 4

    public static func < (lhs: HandlerPriority, rhs: HandlerPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum KeyHandlerResult {
    case invoked
    case rejected
    case invokeNext
}

public final class LoomWindowRouter {
    public typealias Action = (LoomInputEvent) -> KeyHandlerResult
    private typealias ShortcutAction = (LoomInputEvent?) -> KeyHandlerResult
    private typealias ShortcutHandler = Handler<ShortcutAction>

    private struct Handler<Action> {
        weak var owner: AnyObject?
        let priority: HandlerPriority
        let order: Int
        let modifiers: LoomModifierFlags?
        let action: Action

        static func runsBefore(_ a: Self, _ b: Self) -> Bool { a.priority == b.priority ? a.order > b.order : a.priority > b.priority }
    }

    private struct Swipe {
        weak var owner: AnyObject?
        let update: (LoomInputEvent?) -> Void
        var isEnding = false
    }

    public static let anyKey = UInt16.max
    public static let movementKeys: Set<UInt16> = [53, 123, 124, 48, 126, 125, 49]
    private static let enter = UInt16(36), keypadEnter = UInt16(76)
    private var keys: [UInt16: [Handler<Action>]] = [:]
    private var shortcuts: [String: [ShortcutHandler]] = [:]
    private var pointers: [LoomEventKind: [Handler<Action>]] = [:]
    private var responders: [Handler<(ignored: Set<UInt16>, target: () -> LoomFocusTarget?)>] = []
    private var copies: [Handler<() -> Void>] = []
    private var order = 0
    private var swipe: Swipe?
    private let endsSwipeWithOwner: Bool
    public private(set) var isSwipeBlocked = false
    public var isSwiping: Bool { swipe?.owner != nil }
    public var commands: (LoomInputEvent) -> [String] = { _ in [] }

    public init(endsSwipeWithOwner: Bool = false) { self.endsSwipeWithOwner = endsSwipeWithOwner }

    private func handler<Action>(_ owner: AnyObject, _ priority: HandlerPriority, _ modifiers: LoomModifierFlags? = nil, _ action: Action) -> Handler<Action> {
        order += 1
        return Handler(owner: owner, priority: priority, order: order, modifiers: modifiers, action: action)
    }

    private static func insert<Action>(_ handler: Handler<Action>, into handlers: inout [Handler<Action>]) {
        var index = handlers.count
        while index > 0, handlers[index - 1].priority <= handler.priority {
            index -= 1
        }
        handlers.insert(handler, at: index)
    }

    private static func codes(_ code: UInt16) -> [UInt16] { code == enter ? [enter, keypadEnter] : [code] }

    public func setKey(_ code: UInt16, with owner: AnyObject, priority: HandlerPriority, modifiers: LoomModifierFlags? = nil, _ action: @escaping Action) {
        for code in Self.codes(code) {
            var handlers = keys[code] ?? []
            Self.insert(handler(owner, priority, modifiers, action), into: &handlers)
            keys[code] = handlers
        }
    }

    public func removeKey(_ code: UInt16, of owner: AnyObject, modifiers: LoomModifierFlags? = nil) {
        for code in Self.codes(code) { keys[code]?.removeAll { ($0.owner == nil || $0.owner === owner) && $0.modifiers == modifiers } }
    }

    public func setShortcut(_ command: String, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping (LoomInputEvent?) -> KeyHandlerResult) {
        var handlers = shortcuts[command] ?? []
        Self.insert(handler(owner, priority, nil, action), into: &handlers)
        shortcuts[command] = handlers
    }

    public func removeShortcut(_ command: String, of owner: AnyObject) { shortcuts[command]?.removeAll { $0.owner == nil || $0.owner === owner } }

    private func boundHandlers(for event: LoomInputEvent) -> [ShortcutHandler] {
        let names = commands(event)
        guard !names.isEmpty else { return [] }
        if names.count == 1 {
            let source = shortcuts[names[0]] ?? []
            if source.contains(where: { $0.owner == nil }) {
                var live: [ShortcutHandler] = []
                live.reserveCapacity(source.count)
                for item in source where item.owner != nil { live.append(item) }
                return live
            }
            return source
        }
        var sources: [[ShortcutHandler]] = []
        sources.reserveCapacity(names.count)
        for name in names { sources.append(shortcuts[name] ?? []) }
        var cursors = [Int](repeating: 0, count: sources.count)
        var bound: [ShortcutHandler] = []
        while true {
            var best = -1
            var bestPriority = HandlerPriority.gesture
            var bestOrder = 0
            for sourceIndex in 0..<sources.count {
                let cursor = cursors[sourceIndex]
                if cursor < sources[sourceIndex].count {
                    let candidate = sources[sourceIndex][cursor]
                    if best < 0 || candidate.priority > bestPriority || (candidate.priority == bestPriority && candidate.order > bestOrder) {
                        best = sourceIndex
                        bestPriority = candidate.priority
                        bestOrder = candidate.order
                    }
                }
            }
            guard best >= 0 else { break }
            let next = sources[best][cursors[best]]
            cursors[best] += 1
            if next.owner != nil { bound.append(next) }
        }
        return bound
    }

    public func perform(shortcut command: String, event: LoomInputEvent? = nil) -> KeyHandlerResult {
        let candidates = shortcuts[command] ?? []
        let handlers = candidates.contains(where: { $0.owner == nil }) ? candidates.filter { $0.owner != nil } : candidates
        for handler in handlers {
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        return .rejected
    }

    public func setPointer(_ kind: LoomEventKind, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping Action) {
        if priority == .gesture { pointers[kind]?.removeAll { $0.priority == priority && $0.owner === owner } }
        var handlers = pointers[kind] ?? []
        Self.insert(handler(owner, priority, nil, action), into: &handlers)
        pointers[kind] = handlers
    }

    public func removePointer(_ kind: LoomEventKind, of owner: AnyObject) { pointers[kind]?.removeAll { $0.owner == nil || $0.owner === owner } }

    public func setResponder(with owner: AnyObject, priority: HandlerPriority, ignoring: Set<UInt16> = [], _ target: @escaping () -> LoomFocusTarget?) {
        Self.insert(handler(owner, priority, nil, (ignoring, target)), into: &responders)
    }

    public func removeResponder(of owner: AnyObject) { responders.removeAll { $0.owner == nil || $0.owner === owner } }

    public func responderTargets(for event: LoomInputEvent? = nil) -> [() -> LoomFocusTarget?] {
        if let event, !event.eventModifiers.isDisjoint(with: [.option, .command, .control]) { return [] }
        let handlers = responders
        var targets: [() -> LoomFocusTarget?] = []
        for handler in handlers where handler.owner != nil && (event.map { !handler.action.ignored.contains($0.keyCode) } ?? true) {
            targets.append(handler.action.target)
        }
        return targets
    }

    public func setCopy(with owner: AnyObject, _ action: @escaping () -> Void) {
        copies.removeAll { $0.owner == nil || $0.owner === owner }
        copies.append(handler(owner, .low, nil, action))
    }

    public var copy: (() -> Void)? { copies.last { $0.owner != nil }?.action }

    private func purge<Key: Hashable, Action>(_ map: inout [Key: [Handler<Action>]], of owner: AnyObject?) {
        var needed = false
        scan: for handlers in map.values {
            for handler in handlers where handler.owner == nil || (owner != nil && handler.owner === owner) {
                needed = true
                break scan
            }
        }
        guard needed else { return }
        map = map.mapValues { handlers in
            handlers.filter { $0.owner != nil && $0.owner !== owner }
        }
    }

    private func purge<Action>(_ handlers: inout [Handler<Action>], of owner: AnyObject?) {
        var needed = false
        for handler in handlers where handler.owner == nil || (owner != nil && handler.owner === owner) {
            needed = true
            break
        }
        guard needed else { return }
        handlers.removeAll { $0.owner == nil || (owner != nil && $0.owner === owner) }
    }

    public func removeAll(of owner: AnyObject?) {
        if swipe?.owner == nil {
            swipe = nil
        } else if swipe?.owner === owner, swipe?.isEnding == false {
            endsSwipeWithOwner ? abortSwipe() : (swipe = nil)
        }
        purge(&keys, of: owner)
        purge(&shortcuts, of: owner)
        purge(&pointers, of: owner)
        purge(&responders, of: owner)
        purge(&copies, of: owner)
    }

    public func track(_ owner: AnyObject, _ update: @escaping (LoomInputEvent?) -> Void) { swipe = Swipe(owner: owner, update: update) }

    public func abortSwipe() {
        let previous = swipe
        swipe = nil
        previous?.update(nil)
    }

    public func key(_ event: LoomInputEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult? {
        removeAll(of: nil)
        let own = keys[event.keyCode] ?? []
        let bound = boundHandlers(for: event)
        let any = keys[Self.anyKey] ?? []
        for handler in any where handler.owner != nil {
            if let first = own.first {
                if handler.priority < first.priority { continue }
                if let modifiers = first.modifiers, event.eventModifiers.isSuperset(of: modifiers), handler.priority != .supreme { continue }
            }
            if !bound.isEmpty, handler.priority != .supreme { continue }
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        var plain = 0, named = 0
        while plain < own.count || named < bound.count {
            if named < bound.count, plain >= own.count || bound[named].priority >= own[plain].priority {
                let next = bound[named]
                named += 1
                guard isKeyWindow() else { continue }
                let result = next.action(event)
                if result != .rejected { return result }
            } else if plain < own.count {
                let next = own[plain]
                plain += 1
                if next.owner == nil { continue }
                if let modifiers = next.modifiers, !event.eventModifiers.isSuperset(of: modifiers) { continue }
                guard isKeyWindow() else { continue }
                let result = next.action(event)
                if result != .rejected { return result }
            }
        }
        return nil
    }

    private func takes(_ event: LoomInputEvent) -> Bool {
        let handlers = pointers[event.eventKind] ?? []
        for handler in handlers where handler.owner != nil {
            switch handler.action(event) {
            case .invoked: return true
            case .rejected: continue
            case .invokeNext: return false
            }
        }
        return false
    }

    public func pointer(_ event: LoomInputEvent, blocksSwipe: () -> Bool) -> Bool {
        let scrolls = event.eventKind == .scroll, began = scrolls && event.eventPhase == .began
        if began, isSwiping { abortSwipe() }
        isSwipeBlocked = began && blocksSwipe()
        if takes(event) { return true }
        guard isSwiping, event.eventKind == .secondaryDown || (scrolls && !began) else { return false }
        let ending = !scrolls || event.eventPhase == .ended || event.eventPhase == .cancelled
        if ending { swipe?.isEnding = true }
        swipe?.update(event)
        if ending, swipe?.isEnding == true { swipe = nil }
        return false
    }
}
