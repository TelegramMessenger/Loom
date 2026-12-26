import Foundation

public struct LoomScreenContract: Codable, Equatable {
    public let version: Int
    public let states: [String: String]
    public let handlers: [String: Int]
    public let events: [String: [Int]]
    public let ids: [String]

    public init(_ document: Document) {
        version = document.meta["contractVersion"]?.asInt ?? 1
        var states = [String: String]()
        for slot in document.state {
            switch slot.initial {
            case .null: states[slot.name] = "any"
            case .bool: states[slot.name] = "bool"
            case .int, .double: states[slot.name] = "number"
            case .string: states[slot.name] = "string"
            case .list: states[slot.name] = "list"
            case .record: states[slot.name] = "record"
            case .spans: states[slot.name] = "spans"
            }
        }
        self.states = states
        handlers = Dictionary(document.handlers.map { ($0.name, $0.parameters) }, uniquingKeysWith: { first, _ in first })
        var signals = [String: Set<Int>]()
        for op in document.actions.flatMap(\.ops) {
            op.visit { if case let .emit(name, args) = $0 { signals[name, default: []].insert(args.count) } }
        }
        events = signals.mapValues { $0.sorted() }
        ids = Set(document.nodes.compactMap { node -> String? in
            guard case let .constant(.string(id))? = node.prop(.id), !id.isEmpty else { return nil }
            return id
        }).sorted()
    }

    public var hostEvents: [String: [Int]] {
        events.filter { handlers[$0.key] == nil }
    }

    public func accepts(_ candidate: LoomScreenContract) -> Bool {
        version == candidate.version && hostEvents == candidate.hostEvents &&
        states.allSatisfy { key, kind in
            guard let actual = candidate.states[key] else { return false }
            return kind == "any" || kind == actual
        } && handlers.allSatisfy { candidate.handlers[$0.key] == $0.value } &&
        Set(ids).isSubset(of: candidate.ids)
    }
}
