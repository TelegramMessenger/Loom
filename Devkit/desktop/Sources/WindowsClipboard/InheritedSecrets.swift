#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices

final class InheritedSecrets: PlatformSecrets {
    private struct Name: Codable, Hashable { let service, account: String }

    private let own: PlatformSecrets, earlier: PlatformSecrets, taken: URL
    private let lock = NSLock()

    init(own: PlatformSecrets, earlier: PlatformSecrets, taken: URL) { (self.own, self.earlier, self.taken) = (own, earlier, taken) }

    private func takenNames() throws -> Set<Name> {
        guard FileManager.default.fileExists(atPath: taken.path) else { return [] }
        do { return try JSONDecoder().decode(Set<Name>.self, from: Data(contentsOf: taken)) } catch { throw PlatformSecretsError.failed }
    }

    private func take(_ name: Name) throws {
        let names = try takenNames()
        guard !names.contains(name) else { return }
        do {
            try FileManager.default.createDirectory(at: taken.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(names.union([name])).write(to: taken, options: .atomic)
        } catch { throw PlatformSecretsError.failed }
    }

    private func left(_ service: String) throws -> [String] {
        let names = try takenNames()
        return try earlier.accounts(service: service).filter { !names.contains(Name(service: service, account: $0)) }
    }

    func services(prefix: String) throws -> [String] {
        try lock.withLock {
            let waiting = try earlier.services(prefix: prefix).filter { try !left($0).isEmpty }
            return Set(try own.services(prefix: prefix)).union(waiting).sorted()
        }
    }

    func accounts(service: String) throws -> [String] {
        try lock.withLock { Set(try own.accounts(service: service)).union(try left(service)).sorted() }
    }

    func read(service: String, account: String) throws -> Data? {
        try lock.withLock {
            if let secret = try own.read(service: service, account: account) { return secret }
            let name = Name(service: service, account: account)
            guard try !takenNames().contains(name), let secret = try earlier.read(service: service, account: account) else { return nil }
            if (try? own.add(secret, service: service, account: account)) != nil { try? take(name) }
            return secret
        }
    }

    func add(_ secret: Data, service: String, account: String) throws {
        try lock.withLock { try own.add(secret, service: service, account: account) }
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try lock.withLock { try own.replace(secret, service: service, account: account) }
    }

    func remove(service: String, account: String) throws {
        try lock.withLock {
            if try left(service).contains(account) { try take(Name(service: service, account: account)) }
            try own.remove(service: service, account: account)
        }
    }
}
#endif
