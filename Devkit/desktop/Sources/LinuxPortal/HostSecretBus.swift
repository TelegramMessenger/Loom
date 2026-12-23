import Foundation
import PlatformLinux
import PlatformServices

public final class HostSecretBus: SecretServiceBus {
    private enum Operation: UInt32 {
        case available, openSession, defaultCollection, isLocked, search, attributes, secret, setSecret, create, unlock, delete, complete
    }

    private init() {}

    public static func connect() -> HostSecretBus? {
        let bus = HostSecretBus()
        return (try? bus.call(.available)) == nil ? nil : bus
    }

    public func openSession() throws -> String { try text(call(.openSession)) }

    public func defaultCollection() throws -> String? {
        let found = try call(.defaultCollection)
        return found.isEmpty ? nil : try text(found)
    }

    public func isLocked(collection: String) throws -> Bool { try flag(call(.isLocked, [collection])) }

    public func search(attributes: [String: String]) throws -> [SecretServiceItem] {
        try pairs(call(.search, words(attributes))).map { SecretServiceItem(path: try text([$0.1]), isLocked: try flag([$0.0])) }
    }

    public func attributes(item: String) throws -> [String: String] {
        let named = try pairs(call(.attributes, [item])).map { (try text([$0.0]), try text([$0.1])) }
        return Dictionary(named) { value, _ in value }
    }

    public func secret(item: String, session: String) throws -> Data { try only(call(.secret, [item, session])) }

    public func setSecret(_ secret: Data, item: String, session: String) throws {
        _ = try call(.setSecret, secret: secret, [item, session])
    }

    public func create(collection: String, label: String, attributes: [String: String], secret: Data, session: String) throws -> SecretServiceStep {
        try step(call(.create, secret: secret, [collection, session, label] + words(attributes)))
    }

    public func unlock(_ objects: [String]) throws -> SecretServiceStep { try step(call(.unlock, objects)) }
    public func delete(item: String) throws -> SecretServiceStep { try step(call(.delete, [item])) }
    public func complete(prompt: String) throws -> Bool { try flag(call(.complete, [prompt])) }

    private func call(_ operation: Operation, secret: Data? = nil, _ words: [String] = []) throws -> [Data] {
        let arguments = (secret.map { [$0] } ?? []) + words.map { Data($0.utf8) }
        guard let results = HostSecretCalls.perform(operation.rawValue, arguments) else { throw PlatformSecretsError.failed }
        return results
    }

    private func words(_ attributes: [String: String]) -> [String] { attributes.flatMap { [$0.key, $0.value] } }

    private func only(_ results: [Data]) throws -> Data {
        guard results.count == 1 else { throw PlatformSecretsError.failed }
        return results[0]
    }

    private func text(_ results: [Data]) throws -> String {
        guard let text = String(data: try only(results), encoding: .utf8) else { throw PlatformSecretsError.failed }
        return text
    }

    private func flag(_ results: [Data]) throws -> Bool { try only(results) == Data([1]) }

    private func pairs(_ results: [Data]) throws -> [(Data, Data)] {
        guard results.count.isMultiple(of: 2) else { throw PlatformSecretsError.failed }
        return stride(from: 0, to: results.count, by: 2).map { (results[$0], results[$0 + 1]) }
    }

    private func step(_ results: [Data]) throws -> SecretServiceStep {
        guard results.count == 2 else { throw PlatformSecretsError.failed }
        let path = try text([results[1]])
        return try flag([results[0]]) ? .prompt(path) : .done(path)
    }
}
