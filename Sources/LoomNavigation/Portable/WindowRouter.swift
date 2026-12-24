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
    private var shortcuts: [String: [Handler<(LoomInputEvent?) -> KeyHandlerResult>]] = [:]
    private var pointers: [LoomEventKind: [Handler<Action>]] = [:]
    package var dropsPress = false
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

    private static func codes(_ code: UInt16) -> [UInt16] { code == enter ? [enter, keypadEnter] : [code] }

    public func setKey(_ code: UInt16, with owner: AnyObject, priority: HandlerPriority, modifiers: LoomModifierFlags? = nil, _ action: @escaping Action) {
        for code in Self.codes(code) { keys[code, default: []].append(handler(owner, priority, modifiers, action)) }
    }

    public func removeKey(_ code: UInt16, of owner: AnyObject, modifiers: LoomModifierFlags? = nil) {
        for code in Self.codes(code) { keys[code]?.removeAll { ($0.owner == nil || $0.owner === owner) && $0.modifiers == modifiers } }
    }

    public func setShortcut(_ command: String, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping (LoomInputEvent?) -> KeyHandlerResult) {
        shortcuts[command, default: []].append(handler(owner, priority, nil, action))
    }

    public func removeShortcut(_ command: String, of owner: AnyObject) { shortcuts[command]?.removeAll { $0.owner == nil || $0.owner === owner } }

    public func perform(shortcut command: String, event: LoomInputEvent? = nil) -> KeyHandlerResult {
        for handler in (shortcuts[command] ?? []).filter({ $0.owner != nil }).sorted(by: Handler.runsBefore) {
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        return .rejected
    }

    public func setPointer(_ kind: LoomEventKind, with owner: AnyObject, priority: HandlerPriority, _ action: @escaping Action) {
        if priority == .gesture { pointers[kind]?.removeAll { $0.priority == priority && $0.owner === owner } }
        pointers[kind, default: []].append(handler(owner, priority, nil, action))
    }

    public func removePointer(_ kind: LoomEventKind, of owner: AnyObject) { pointers[kind]?.removeAll { $0.owner == nil || $0.owner === owner } }

    public func setResponder(with owner: AnyObject, priority: HandlerPriority, ignoring: Set<UInt16> = [], _ target: @escaping () -> LoomFocusTarget?) {
        responders.append(handler(owner, priority, nil, (ignoring, target)))
    }

    public func removeResponder(of owner: AnyObject) { responders.removeAll { $0.owner == nil || $0.owner === owner } }

    public func responderTargets(for event: LoomInputEvent? = nil) -> [() -> LoomFocusTarget?] {
        if let event, !event.eventModifiers.isDisjoint(with: [.option, .command, .control]) { return [] }
        return responders.sorted(by: Handler.runsBefore).filter { handler in
            handler.owner != nil && event.map { !handler.action.ignored.contains($0.keyCode) } != false
        }.map(\.action.target)
    }

    public func setCopy(with owner: AnyObject, _ action: @escaping () -> Void) {
        copies.removeAll { $0.owner == nil || $0.owner === owner }
        copies.append(handler(owner, .low, nil, action))
    }

    public var copy: (() -> Void)? { copies.last { $0.owner != nil }?.action }

    public func removeAll(of owner: AnyObject?) {
        func stays<Action>(_ handler: Handler<Action>) -> Bool { handler.owner != nil && handler.owner !== owner }
        if swipe?.owner == nil {
            swipe = nil
        } else if swipe?.owner === owner, swipe?.isEnding == false {
            endsSwipeWithOwner ? abortSwipe() : (swipe = nil)
        }
        keys = keys.mapValues { $0.filter(stays) }
        shortcuts = shortcuts.mapValues { $0.filter(stays) }
        pointers = pointers.mapValues { $0.filter(stays) }
        responders = responders.filter(stays)
        copies = copies.filter(stays)
    }

    public func track(_ owner: AnyObject, _ update: @escaping (LoomInputEvent?) -> Void) { swipe = Swipe(owner: owner, update: update) }

    public func abortSwipe() {
        let previous = swipe
        swipe = nil
        previous?.update(nil)
    }

    public func key(_ event: LoomInputEvent, isKeyWindow: () -> Bool) -> KeyHandlerResult? {
        removeAll(of: nil)
        let own = (keys[event.keyCode] ?? []).sorted(by: Handler.runsBefore)
        let bound = commands(event).flatMap { shortcuts[$0] ?? [] }.filter { $0.owner != nil }.sorted(by: Handler.runsBefore)
        for handler in (keys[Self.anyKey] ?? []).sorted(by: Handler.runsBefore) where handler.owner != nil {
            if let first = own.first {
                if handler.priority < first.priority { continue }
                if let modifiers = first.modifiers, event.eventModifiers.isSuperset(of: modifiers), handler.priority != .supreme { continue }
            }
            if !bound.isEmpty, handler.priority != .supreme { continue }
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        var plain = own[...], named = bound[...]
        while !plain.isEmpty || !named.isEmpty {
            if let next = named.first, plain.first.map({ next.priority >= $0.priority }) ?? true {
                named.removeFirst()
                guard isKeyWindow() else { continue }
                let result = next.action(event)
                if result != .rejected { return result }
            } else if let next = plain.popFirst() {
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
        for handler in (pointers[event.eventKind] ?? []).sorted(by: Handler.runsBefore) where handler.owner != nil {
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
