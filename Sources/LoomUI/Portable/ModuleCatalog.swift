import Foundation
import LoomBridge
import LoomCore

public struct LoomServedSource: Equatable {
    public let id: String
    public let text: String
    public let url: URL
}

public final class LoomSourceCatalog {
    public typealias Validate = (URL, Data) throws -> Void

    private let lock = NSLock()
    private var kept: LoomBridgeObject?
    private var answers: [String: [String: [String]]] = [:]
    private var epoch = 0
    private var screens: [String: URL] = [:]
    private var modules: [String: URL] = [:]
    private var check: Validate?
    private var version = 0
    private static let lockedScreenLock = NSLock()
    private static var lockedScreenStorage: ((String) -> Bool)?

    public static var lockedScreen: ((String) -> Bool)? {
        get {
            lockedScreenLock.lock()
            defer { lockedScreenLock.unlock() }
            return lockedScreenStorage
        }
        set {
            lockedScreenLock.lock()
            lockedScreenStorage = newValue
            lockedScreenLock.unlock()
        }
    }

    public init() {}

    public var generation: Int { lock.withLock { version } }
    public var moduleIDs: [String] { lock.withLock { modules.keys.sorted() } }
    public var hasModules: Bool { lock.withLock { !modules.isEmpty } }
    public var validate: Validate? { lock.withLock { check } }

    public func isModule(_ id: String) -> Bool { lock.withLock { modules[id] != nil } }
    public func url(of id: String) -> URL? { lock.withLock { screens[id] ?? modules[id] } }

    public func update(screens next: [String: URL], validate: Validate? = nil) {
        let rows = next.flatMap { Array("\($0.key)\0\($0.value.path)\0".utf8) }
        let listed = try? LoomBridgeObject(LoomCompilerCall.run { kind, _ in kind == 0 ? Array(#"{"operation":"catalog"}"#.utf8) : rows })
        let files = listed.flatMap { Self.ask($0, "modules", "", nil)?.answers }
        let found = files?.compactMapValues { $0.first.map { URL(fileURLWithPath: $0, isDirectory: false) } }
        lock.withLock {
            check = validate
            if kept != nil, screens == next, modules == found { return }
            (kept, answers, epoch, version) = (found == nil ? nil : listed, [:], epoch + 1, version + 1)
            (screens, modules) = (next, found ?? [:])
        }
    }

    private static func text(in file: URL, _ validate: Validate?) -> String? {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size <= LoomRuntimeLimits.sourceBytes, let data = try? Data(contentsOf: file) else { return nil }
        if let validate {
            guard (try? validate(file, data)) != nil else { return nil }
        }
        return String(data: data, encoding: .utf8)
    }

    public func source(of id: String) -> LoomServedSource? {
        guard let file = url(of: id)?.resolvedFile, let text = Self.text(in: file, validate) else { return nil }
        return LoomServedSource(id: id, text: text, url: file)
    }

    private static func ask(_ kept: LoomBridgeObject, _ question: String, _ id: String, _ validate: Validate?) -> (answers: [String: [String]], isSettled: Bool)? {
        let locked = lockedScreen
        let fields: [String: Any] = ["operation": "catalog", "catalog": kept.id, "question": question, "id": id]
        guard let request = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        let reply = try? withExtendedLifetime(kept) {
            try LoomCompilerCall.run { kind, asked in
                let name = String(decoding: asked, as: UTF8.self)
                switch kind {
                case 0: return Array(request)
                case 1: return text(in: URL(fileURLWithPath: name, isDirectory: false).resolvedFile, validate).map { Array($0.utf8) + [1] } ?? [0]
                case 2: return [locked?(name) == true ? 1 : 0]
                default: return nil
                }
            }.bytes()
        }
        guard let reply, let found = try? JSONSerialization.jsonObject(with: Data(reply)) as? [String: Any],
              let answers = found["answers"] as? [String: [String]] else { return nil }
        return (answers, found["settled"] as? Bool == true)
    }

    private func answer(_ question: String, _ id: String) -> [String]? {
        if let known = lock.withLock({ answers[question]?[id] }) { return known }
        let (kept, validate, started) = lock.withLock { (self.kept, check, epoch) }
        guard let kept, let found = Self.ask(kept, question, id, validate) else { return nil }
        lock.withLock {
            guard epoch == started else { return }
            if found.isSettled { answers[question, default: [:]].merge(found.answers) { $1 } } else { (answers, epoch) = ([:], epoch + 1) }
        }
        return found.answers[id]
    }

    public func closure(of id: String) -> Set<String> { Set(answer("closure", id) ?? moduleIDs) }

    public func importers(of module: String) -> [String] { answer("importers", module) ?? lock.withLock { screens.keys.sorted() } }

    public func lockReason(of module: String) -> String? {
        isModule(module) ? (answer("locks", module) ?? ["\(module) can't be checked"]).first : nil
    }

    static func isSensitive(_ source: String) -> Bool? {
        guard source.contains("sensitive") else { return false }
        return (try? LoomScreenResolver.answer(["op": "sensitive", "source": source]))?["sensitive"] as? Bool
    }

    public static func moduleDependents(_ ids: Set<String>, among screens: Set<String>, catalog: LoomSourceCatalog?) -> Set<String> {
        guard let catalog, case let modules = ids.filter(catalog.isModule), !modules.isEmpty else { return [] }
        return screens.filter { !catalog.closure(of: $0).isDisjoint(with: modules) }
    }
}
