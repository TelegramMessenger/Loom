import Foundation
import LoomCore

public struct LoomInputToken: Equatable {
    public var id: Int64
    public var title: String

    public init(id: Int64, title: String) {
        self.id = id
        self.title = title
    }

    static func list(_ value: Value) -> [LoomInputToken] {
        (value.asList ?? []).enumerated().map { index, item in
            if case let .record(r) = item {
                return LoomInputToken(id: Int64(r["id"]?.asInt ?? index), title: r["title"]?.text ?? r["name"]?.text ?? "")
            }
            return LoomInputToken(id: Int64(index), title: item.text)
        }
    }
}

struct LoomTokenChange: Equatable {
    let added: [LoomInputToken]
    let rearranged: Bool

    init(from tokens: [LoomInputToken], to list: [LoomInputToken]) {
        let known = Set(tokens.map(\.id))
        added = list.filter { !known.contains($0.id) }
        let unique = Set(list.map(\.id)).count == list.count && known.count == tokens.count
        rearranged = unique && tokens.count + added.count == list.count && tokens + added != list
    }

    static func removed(from tokens: [LoomInputToken], to list: [LoomInputToken]) -> [LoomInputToken] {
        let kept = Set(list.map(\.id))
        return tokens.filter { !kept.contains($0.id) }
    }
}

struct LoomTokenStep: Equatable {
    enum Key { case left, right, deleteBackward, insertNewline }
    enum Action: Equatable { case keep, select(Int?), edit, remove(Int), removeAtStart }

    let action: Action
    let handled: Bool

    private init(_ action: Action, handled: Bool) {
        self.action = action
        self.handled = handled
    }

    init(_ key: Key?, enabled: Bool, text: NSRange, selected: Int?, count: Int, removesAtStart: Bool) {
        if !enabled || key == .insertNewline {
            self.init(.keep, handled: true)
        } else if text.length > 0 {
            self.init(.select(nil), handled: false)
        } else if text.location > 0 {
            self.init(.keep, handled: false)
        } else {
            switch (key, selected) {
            case let (.left?, index?): self.init(.select(max(index - 1, 0)), handled: true)
            case (.left?, nil): self.init(count > 0 ? .select(count - 1) : .keep, handled: true)
            case let (.right?, index?): self.init(index + 1 == count ? .edit : .select(index + 1), handled: true)
            case let (.deleteBackward?, index?): self.init(.remove(index), handled: true)
            case (.deleteBackward?, nil) where count > 0: self.init(.select(count - 1), handled: true)
            case (.deleteBackward?, nil) where removesAtStart: self.init(.removeAtStart, handled: true)
            default: self.init(.keep, handled: false)
            }
        }
    }

    static func afterRemoving(_ index: Int, count: Int) -> Action {
        count == 0 || index == count ? .edit : .select(min(index, count - 1))
    }
}

struct LoomTokenFieldState {
    enum TextChange: Equatable { case none, show, report }

    private(set) var tokens: [LoomInputToken] = []
    private var failed: [Int64] = []
    private var text = ""

    mutating func typed(_ text: String) -> Bool {
        guard text != self.text else { return false }
        self.text = text
        return true
    }

    mutating func removed(leaving list: [LoomInputToken]) -> [LoomInputToken] {
        let gone = LoomTokenChange.removed(from: tokens, to: list)
        tokens = list
        return gone
    }

    mutating func update(tokens value: Value) -> [LoomInputToken]? {
        let list = LoomInputToken.list(value)
        guard list != tokens else { return nil }
        tokens = list
        return list
    }

    mutating func update(failed value: Value) -> [Int64]? {
        let failed = (value.asList ?? []).compactMap { $0.asInt.map(Int64.init) }
        guard failed != self.failed else { return nil }
        self.failed = failed
        return failed
    }

    mutating func update(text: String, shown: String) -> TextChange {
        if typed(text) { return text == shown ? .none : .show }
        return text == shown ? .none : .report
    }
}
