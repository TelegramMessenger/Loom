import CLoomBridge
import Foundation
import LoomBridge
import LoomCore

public struct LoomOverrideError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

package struct LoomChangedScreens {
    package let fields: [String: Any]
    package let body: Data

    package static func ask(_ name: String, _ fields: [String: Any?] = [:], body: Data = Data(), signer: LoomOverrideSigner? = nil) throws -> LoomChangedScreens {
        var question = fields.compactMapValues { $0 }
        question["ask"] = name
        question["key"] = signer?.key(asking: false)
        let answer = try answer(question, body)
        guard let signer, answer.fields["key"] != nil else { return answer }
        question["key"] = signer.key(asking: true)
        return try Self.answer(question, body)
    }

    private static func answer(_ question: [String: Any], _ body: Data) throws -> LoomChangedScreens {
        let json = try JSONSerialization.data(withJSONObject: question), input = [UInt8](json) + body
        let bytes = try loom_changed_screens(UInt64(json.count), input, input.count).bytes()
        guard bytes.count >= 4 else { throw LoomOverrideError("no answer about a changed screen") }
        let start = 4 + bytes[..<4].reversed().reduce(0) { $0 << 8 | Int($1) }
        let fields = try JSONSerialization.jsonObject(with: Data(bytes[4..<start])) as? [String: Any] ?? [:]
        if let error = fields["error"] as? String { throw LoomOverrideError(error) }
        return LoomChangedScreens(fields: fields, body: Data(bytes[start...]))
    }

    package subscript(_ name: String) -> [String: Any]? { fields[name] as? [String: Any] }
    var isMade: Bool { fields["made"] as? Bool == true }
    var text: String { String(decoding: body, as: UTF8.self) }
}

public enum LoomOverrideSignature: String {
    case signed, unsigned, mismatch, noKey

    init(_ answer: LoomChangedScreens) { self = (answer.fields["signature"] as? String).flatMap(Self.init) ?? .mismatch }
}

public final class LoomOverrideSigner {
    public static let keyLength = 32

    private let fetch: () -> Data?
    private let lock = NSLock()
    private var known: Data?

    public init(key: @escaping () -> Data?) { fetch = key }

    fileprivate func key(asking: Bool) -> String {
        lock.withLock {
            if known == nil, asking { known = fetch().flatMap { $0.count >= Self.keyLength ? $0 : nil } }
            return known?.base64EncodedString() ?? (asking ? "" : "ask")
        }
    }

    public func signature(fileName: String, data: Data) -> Data? {
        guard let answer = try? LoomChangedScreens.ask("sign", ["name": fileName], body: data, signer: self), answer.isMade else { return nil }
        return answer.body
    }

    public func verify(fileName: String, data: Data, sidecar: Data) -> LoomOverrideSignature {
        (try? LoomChangedScreens.ask("verify", ["name": fileName, "sidecar": sidecar.base64EncodedString()], body: data, signer: self)).map(LoomOverrideSignature.init) ?? .mismatch
    }

    public static func encode(_ signature: Data) -> Data {
        Data((signature.map { String(format: "%02x", $0) }.joined() + "\n").utf8)
    }
}

public struct LoomOverrideVersioning {
    public var flavour: String
    public var build: String
    public var abi: String
    public var revision: () -> Int64
    public var screen: (String) -> String
    public var baselineDocument: ((String) -> Document?)?
    public var baselineModules: ((String) -> LoomModuleResolver?)?

    public init(flavour: String, build: String, abi: String, revision: @escaping () -> Int64 = { 0 }, screen: @escaping (String) -> String = { _ in "" }) {
        self.flavour = flavour
        self.build = build
        self.abi = abi
        self.revision = revision
        self.screen = screen
    }

    package func base(id: String) -> [String: Any] {
        ["flavour": flavour, "build": build, "revision": NSNumber(value: revision()), "abi": abi, "screen": screen(id)]
    }
}

public struct LoomOverrideRecord {
    package let json: [String: Any]
    package let report: [String: Any]

    public var id: String { text("id") }
    public var request: String { text("request") }
    public var reason: String { text("reason") }
    public var redoRequested: Date? { (json["redoRequested"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } }
    package var state: String { text("state") }
    package var diff: String { text("diff") }
    package var isActive: Bool { ["current", "reapplied"].contains(state) }

    init?(_ answer: LoomChangedScreens) {
        guard let json = answer["record"], let report = answer["report"] else { return nil }
        (self.json, self.report) = (json, report)
    }

    private func text(_ name: String) -> String { json[name] as? String ?? "" }

    public static func sha256(_ data: Data) -> String { LoomSHA256.digest(data).map { String(format: "%02x", $0) }.joined() }

    public static func sha256(_ text: String) -> String { sha256(Data(text.utf8)) }
}

public struct LoomOverrideHistory {
    public enum Move {
        case undo(Int), redo(Int), goto(Int)

        var fields: [String: Any?] {
            switch self {
            case let .undo(count): return ["move": "undo", "count": count]
            case let .redo(count): return ["move": "redo", "count": count]
            case let .goto(number): return ["move": "goto", "count": number]
            }
        }
    }

    public static let componentsID = "components"

    public let report: [String: Any]
    public let cursor: [String: Any]
    private let sources: [Int: String]

    init(_ answer: LoomChangedScreens) {
        report = answer["report"] ?? [:]
        cursor = answer["cursor"] ?? [:]
        let versions = answer["history"]?["versions"] as? [[String: Any]] ?? []
        sources = Dictionary(versions.compactMap { version in (version["version"] as? Int).map { ($0, version["source"] as? String ?? "") } }, uniquingKeysWith: { $1 })
    }

    public func source(_ version: Int) -> String? { sources[version] }

    public static func isValidID(_ id: String) -> Bool { id == componentsID || LoomScreenResolver.isValidScreenId(id) }
}

public enum LoomTextMerge {
    public static func unifiedDiff(from old: String, to new: String, name: String, limit: Int? = nil) -> String? {
        guard let answer = try? LoomChangedScreens.ask("diff", ["old": old, "name": name, "limit": limit], body: Data(new.utf8)), answer.isMade else { return nil }
        return answer.text
    }
}

extension LoomScreenResolver {
    func ask(_ name: String, id: String? = nil, _ fields: [String: Any?] = [:], body: Data = Data()) throws -> LoomChangedScreens {
        var question: [String: Any?] = ["folder": directory?.path, "signed": requireSignatures, "id": id, "now": Date().timeIntervalSince1970]
        if let id {
            question["locked"] = isLocked(id)
            question["base"] = currentBase(id: id)
        }
        return try LoomChangedScreens.ask(name, question.merging(fields) { $1 }, body: body, signer: signer)
    }

    public func signature(of url: URL, data: Data) -> LoomOverrideSignature {
        (try? ask("signature", ["path": url.path], body: data)).map(LoomOverrideSignature.init) ?? .mismatch
    }

    public func signature(of url: URL) -> LoomOverrideSignature {
        (try? Data(contentsOf: url)).map { signature(of: url, data: $0) } ?? .unsigned
    }

    func rejection(of url: URL, data: Data) -> String? {
        do { return try ask("rejection", ["path": url.path], body: data).fields["problem"] as? String } catch { return "\(error)" }
    }

    func file(_ url: URL, id: String? = nil) throws -> Data { try ask("file", id: id, ["path": url.path]).body }

    public func writeOverride(id: String, source: String, request: String = "", baseSource: String? = nil) throws {
        try write(id: id, source: source, request: request, before: nil, baseSource: baseSource)
    }

    package func write(id: String, source: String, request: String, before: String?, baseSource: String?, components: Bool = false) throws {
        _ = try ask("write", id: id, ["request": request, "before": before, "base source": baseSource, "components": components], body: Data(source.utf8))
    }

    public func writeComponents(_ source: String) throws { try writeComponents(source, request: "", before: nil) }

    package func writeComponents(_ source: String, request: String, before: String?) throws {
        try write(id: LoomOverrideHistory.componentsID, source: source, request: request, before: before, baseSource: nil, components: true)
    }

    public func removeComponents() throws { _ = try ask("remove", id: LoomOverrideHistory.componentsID, ["components": true]) }

    public func removeOverride(id: String) throws { _ = try ask("remove", id: id) }

    public func record(id: String) -> LoomOverrideRecord? { (try? ask("record", id: id)).flatMap(LoomOverrideRecord.init) }

    public func activeOverrideSource(id: String) -> String? {
        guard let url = overrideURL(id: id), url.pathExtension == "loom", let data = try? file(url, id: id) else { return nil }
        return try? LoomFile.source(data, fileName: url.lastPathComponent)
    }

    package func history(id: String) throws -> LoomOverrideHistory { LoomOverrideHistory(try ask("history", id: id)) }

    package func move(id: String, _ move: LoomOverrideHistory.Move, baseSource: String?, validate: (String) -> String?) throws -> LoomOverrideHistory {
        let next = try ask("move", id: id, move.fields.merging(["base source": baseSource]) { $1 })
        let version = next.fields["version"] as? Int
        if next.fields["ready"] as? Bool != true, let problem = validate(next.text) {
            throw LoomOverrideError("version \(version ?? 0) of \(id) no longer fits the screen: \(problem)")
        }
        return LoomOverrideHistory(try ask("restore", id: id, ["version": version, "base source": baseSource], body: next.body))
    }
}

public final class LoomOverrideReconciler {
    public enum Outcome: Equatable {
        case current, reapplied
        case pending(String), failed(String), skipped(String)

        init(_ answer: LoomChangedScreens) {
            let reason = answer.fields["reason"] as? String ?? ""
            switch answer.fields["outcome"] as? String {
            case "current": self = .current
            case "reapplied": self = .reapplied
            case "pending": self = .pending(reason)
            case "failed": self = .failed(reason)
            default: self = .skipped(reason)
            }
        }
    }

    public static let sourceUnavailable = "the new screen's source is not available yet"

    private let resolver: LoomScreenResolver
    private let baseSource: (String) -> String?
    private let bundledDocument: (String) -> Document?

    public init(resolver: LoomScreenResolver, baseSource: @escaping (String) -> String?, bundledDocument: @escaping (String) -> Document?) {
        self.resolver = resolver
        self.baseSource = baseSource
        self.bundledDocument = bundledDocument
    }

    package func overrideIDs() -> [String] { (try? resolver.ask("changes"))?.fields["ids"] as? [String] ?? [] }

    public func staleIDs(_ ids: Set<String>? = nil) -> [String] {
        overrideIDs().filter { ids?.contains($0) ?? true && (try? resolver.ask("stale", id: $0))?.fields["stale"] as? Bool == true }
    }

    public func reconcile(ids: Set<String>? = nil) -> [String: Outcome] {
        Dictionary(uniqueKeysWithValues: overrideIDs().filter { ids?.contains($0) ?? true }.map { ($0, reconcile(id: $0)) })
    }

    public func reconcile(id: String) -> Outcome {
        do {
            let base = baseSource(id), bundled = bundledDocument(id)
            let step = try resolver.ask("follow", id: id, ["base source": base, "exists": bundled != nil || resolver.isModule(id)])
            guard step.fields["outcome"] == nil else { return Outcome(step) }
            let problem = bundled.map { resolver.validate(id: id, source: step.text, bundled: $0) } ?? resolver.validateModule(id: id, source: step.text)
            return Outcome(try resolver.ask("settle", id: id, ["base source": base, "problem": problem], body: step.body))
        } catch { return .skipped("\(error)") }
    }

    package func records() -> [LoomOverrideRecord] { overrideIDs().compactMap { resolver.record(id: $0) } }

    public func pending() -> [LoomOverrideRecord] { records().filter { $0.state == "pending" } }

    package func previousSource(id: String) -> String? {
        (try? resolver.ask("previous", id: id)).flatMap { $0.fields["found"] as? Bool == true ? $0.text : nil }
    }

    public func markRedoRequested(id: String) { _ = try? resolver.ask("redo", id: id) }

    package func markFailed(id: String, reason: String) throws { _ = try resolver.ask("failed", id: id, ["reason": reason]) }

    package func retry(id: String) throws { _ = try resolver.ask("retry", id: id) }
}
