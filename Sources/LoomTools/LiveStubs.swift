#if DEBUG
import Foundation
import LoomCore
import LoomUI

public final class LoomLiveStubs {
    public static var shared: LoomLiveStubs?

    public struct Event {
        public let function: String
        public let kind: LoomFunction.Kind
        public let arguments: [Value]
        public let screen: String?
        public let mock: String?
        public let warning: String?

        public var call: String {
            "\(function)(\(arguments.map(LoomLiveStubs.describe).joined(separator: ", ")))"
        }

        public var line: String {
            warning.map { "stub: \(call): \($0)" } ?? "stub: \(call)"
        }

        public var json: [String: Any] {
            var out: [String: Any] = ["function": function, "kind": LoomLiveStubs.kindName(kind), "arguments": arguments.map(\.json), "line": line]
            if let screen { out["screen"] = screen }
            if let mock { out["mock"] = mock }
            if let warning { out["warning"] = warning }
            return out
        }
    }

    private struct Mocks {
        let file: String
        let libraries: [String: Value]
        let problem: String?
    }

    private final class Subscription {
        let function: LoomFunction
        let arguments: [Value]
        let screen: String?
        let emit: (Value) -> Void
        var cancelled = false

        init(function: LoomFunction, arguments: [Value], screen: String?, emit: @escaping (Value) -> Void) {
            self.function = function
            self.arguments = arguments
            self.screen = screen
            self.emit = emit
        }
    }

    private let declarations: () -> LoomLibraries
    private let openScreens: () -> [String]
    private let mockURL: (String) -> URL?
    private let screenID: (LoomCall) -> String?
    private let report: (Event, LoomCall?) -> Void
    private let lock = NSLock()
    private var built: (declarations: LoomLibraries, stubs: LoomLibraries)?
    private var mockCache: [String: Mocks?] = [:]
    private var cursors: [String: Int] = [:]
    private var reported: Set<String> = []
    private var subscriptions: [Subscription] = []
    private var history: [Event] = []
    private var observers: [LoomLiveRevisions.Subscription] = []
    public static let historyLimit = 200

    public init(declarations: @escaping () -> LoomLibraries, openScreens: @escaping () -> [String], mockURL: @escaping (String) -> URL?,
                screenID: @escaping (LoomCall) -> String?, report: @escaping (Event, LoomCall?) -> Void) {
        self.declarations = declarations
        self.openScreens = openScreens
        self.mockURL = mockURL
        self.screenID = screenID
        self.report = report
    }

    public convenience init(registry: LoomLiveRegistry, screenID: @escaping (LoomCall) -> String?, report: @escaping (Event, LoomCall?) -> Void) {
        self.init(declarations: { [weak registry] in registry?.libraries ?? LoomLibraries() }, openScreens: { [weak registry] in registry?.openScreenIDs ?? [] },
                  mockURL: { [weak registry] in registry?.mockURL(for: $0) }, screenID: screenID, report: report)
        observers = [
            registry.observeMocks { [weak self] in self?.mocksChanged() },
            registry.observeLibraries { [weak self] in self?.forgetReports() }
        ]
    }

    public var libraries: LoomLibraries {
        let current = declarations()
        lock.lock()
        defer { lock.unlock() }
        if let built, built.declarations === current { return built.stubs }
        let stubs = makeStubs(current)
        built = (current, stubs)
        return stubs
    }

    public var events: [Event] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    public func mocksChanged() {
        lock.lock()
        mockCache = [:]
        cursors = [:]
        reported = []
        subscriptions.removeAll { $0.cancelled }
        let live = subscriptions
        lock.unlock()
        for subscription in live { deliver(subscription, call: nil) }
    }

    private func forgetReports() {
        lock.lock()
        reported = []
        lock.unlock()
    }

    private func makeStubs(_ declarations: LoomLibraries) -> LoomLibraries {
        let engine = Set(LoomLibraries.standard.libraries.keys)
        let hosted = declarations.libraries.values.filter { !engine.contains($0.name) }.sorted { $0.name < $1.name }
        let stubs = LoomLibraries()
        for library in hosted { stubs.declare(library) }
        for library in hosted {
            for function in library.functions {
                switch function.kind {
                case .pure:
                    stubs.implement(function.name) { [weak self] arguments in self?.pure(function, arguments) ?? .null }
                case .action:
                    stubs.implementAction(function.name) { [weak self] arguments, call in self?.action(function, arguments, call) }
                case .source:
                    stubs.implementSource(function.name) { [weak self] arguments, call, emit in self?.source(function, arguments, call, emit) ?? {} }
                case .async:
                    stubs.implementAsync(function.name) { [weak self] arguments, call in
                        guard let self else { return call.reply(.null) }
                        self.async(function, arguments, call)
                    }
                }
            }
        }
        return stubs
    }

    private func mocks(of id: String) -> Mocks? {
        lock.lock()
        if let cached = mockCache[id] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let loaded: Mocks?
        if let url = mockURL(id) {
            do {
                let screen = url.deletingPathExtension().deletingPathExtension().appendingPathExtension("loom")
                let scenario = try LoomScenarioFile.load(beside: screen).resolve(nil)
                loaded = Mocks(file: url.lastPathComponent, libraries: scenario.libraries, problem: nil)
            } catch {
                loaded = Mocks(file: url.lastPathComponent, libraries: [:], problem: "\(url.lastPathComponent) is invalid: \(error)")
            }
        } else {
            loaded = nil
        }
        lock.lock()
        mockCache[id] = loaded
        lock.unlock()
        return loaded
    }

    private func lookup(_ name: String, screen: String?) -> (script: Value?, screen: String?, mock: String?, warning: String?) {
        if let screen {
            guard let mocks = mocks(of: screen) else { return (nil, screen, nil, "no \(screen).mock.json") }
            if let problem = mocks.problem { return (nil, screen, mocks.file, problem) }
            guard let script = mocks.libraries[name] else { return (nil, screen, mocks.file, "no \(name) in \(mocks.file) libraries") }
            return (script, screen, mocks.file, nil)
        }
        for id in openScreens() {
            guard let mocks = mocks(of: id), let script = mocks.libraries[name] else { continue }
            return (script, id, mocks.file, nil)
        }
        return (nil, nil, nil, "no open screen's mock.json has \(name) in libraries")
    }

    private func response(_ name: String, screen: String?, script: Value, advance: Bool) -> LoomMockSession.Response? {
        guard case let .record(record) = script, let sequence = record["sequence"] else { return LoomMockSession.parse(script) }
        guard let replies = sequence.asList, !replies.isEmpty else { return nil }
        guard advance else { return LoomMockSession.parse(replies[0]) }
        let key = (screen ?? "") + "\u{1}" + name
        lock.lock()
        let index = cursors[key, default: 0]
        cursors[key] = index + 1
        lock.unlock()
        return LoomMockSession.parse(replies[min(index, replies.count - 1)])
    }

    private func emitReport(_ event: Event, call: LoomCall?, once: Bool) {
        lock.lock()
        if once {
            let key = [Self.kindName(event.kind), event.screen ?? "", event.function, event.warning ?? ""].joined(separator: "\u{1}")
            guard reported.insert(key).inserted else {
                lock.unlock()
                return
            }
        }
        history.append(event)
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        lock.unlock()
        report(event, call)
    }

    private func pure(_ function: LoomFunction, _ arguments: [Value]) -> Value {
        let found = lookup(function.name, screen: nil)
        let value = found.script.flatMap { response(function.name, screen: found.screen, script: $0, advance: false) }?.value
        emitReport(Event(function: function.name, kind: .pure, arguments: arguments, screen: found.screen, mock: found.mock, warning: found.warning), call: nil, once: true)
        return value ?? Self.empty(function.returnType)
    }

    private func action(_ function: LoomFunction, _ arguments: [Value], _ call: LoomCall) {
        let screen = screenID(call)
        let found = lookup(function.name, screen: screen)
        emitReport(Event(function: function.name, kind: .action, arguments: arguments, screen: found.screen, mock: found.mock, warning: nil), call: call, once: false)
        guard let script = found.script, let response = response(function.name, screen: found.screen, script: script, advance: true) else { return }
        for reply in response.replies {
            guard let handler = reply["handler"]?.asString, !handler.isEmpty else { continue }
            let delay = reply["delayMs"]?.asDouble ?? 0
            guard (0...3_600_000).contains(delay) else { continue }
            let replyArguments = reply["args"]?.asList ?? []
            let event = handler == "$event" ? arguments.first?.text ?? "" : handler
            DispatchQueue.main.asyncAfter(deadline: .now() + delay / 1000) { call.send(event, replyArguments) }
        }
    }

    private func source(_ function: LoomFunction, _ arguments: [Value], _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        let subscription = Subscription(function: function, arguments: arguments, screen: screenID(call), emit: emit)
        lock.lock()
        subscriptions.removeAll { $0.cancelled }
        subscriptions.append(subscription)
        lock.unlock()
        deliver(subscription, call: call)
        return { subscription.cancelled = true }
    }

    private func deliver(_ subscription: Subscription, call: LoomCall?) {
        let name = subscription.function.name
        let found = lookup(name, screen: subscription.screen)
        emitReport(Event(function: name, kind: .source, arguments: subscription.arguments, screen: found.screen, mock: found.mock, warning: found.warning), call: call, once: true)
        guard let script = found.script, let response = response(name, screen: found.screen, script: script, advance: true) else { return }
        if let value = response.value { subscription.emit(value) }
        for publication in response.publications {
            guard let value = publication["value"] else { continue }
            let delay = publication["delayMs"]?.asDouble ?? 0
            guard (0...3_600_000).contains(delay) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay / 1000) {
                if !subscription.cancelled { subscription.emit(value) }
            }
        }
    }

    private func async(_ function: LoomFunction, _ arguments: [Value], _ call: LoomCall) {
        let screen = screenID(call)
        let found = lookup(function.name, screen: screen)
        emitReport(Event(function: function.name, kind: .async, arguments: arguments, screen: found.screen, mock: found.mock, warning: found.warning), call: call, once: found.warning != nil)
        let response = found.script.flatMap { self.response(function.name, screen: found.screen, script: $0, advance: true) }
        let empty = Self.empty(function.returnType)
        let requestedDelay = response?.delay?.asDouble ?? 0
        let delay = (0...3_600_000).contains(requestedDelay) ? requestedDelay : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay / 1000) {
            if let failure = response?.failure {
                call.fail(failure)
            } else {
                call.reply(response?.value ?? empty)
            }
        }
    }

    public static func empty(_ type: String?) -> Value {
        guard let type = type?.trimmingCharacters(in: .whitespaces), !type.isEmpty, !type.hasSuffix("?") else { return .null }
        switch type.lowercased() {
        case "string", "text": return .string("")
        case "int", "integer": return .int(0)
        case "double", "number", "float": return .double(0)
        case "bool", "boolean": return .bool(false)
        case "list", "array": return .list([])
        case "record", "object", "map": return .record(LoomRecord())
        default:
            if type.hasPrefix("[") { return .list([]) }
            if type.hasPrefix("{") { return .record(LoomRecord()) }
            return .null
        }
    }

    static func kindName(_ kind: LoomFunction.Kind) -> String {
        switch kind {
        case .pure: return "pure"
        case .action: return "action"
        case .source: return "source"
        case .async: return "async"
        }
    }

    static func describe(_ value: Value) -> String {
        let object = value.json
        guard JSONSerialization.isValidJSONObject([object]),
              let data = try? JSONSerialization.data(withJSONObject: [object], options: [.sortedKeys]) else { return value.text }
        let text = String(decoding: data, as: UTF8.self)
        let inner = String(text.dropFirst().dropLast())
        return inner.count > 120 ? String(inner.prefix(117)) + "…" : inner
    }
}
#endif
