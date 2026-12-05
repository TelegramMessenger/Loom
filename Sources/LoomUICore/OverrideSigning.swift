import Foundation
import LoomCore
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum LoomOverrideSignature: Equatable {
    case signed
    case unsigned
    case mismatch
    case noKey
}

public struct LoomOverrideError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public final class LoomOverrideSigner {
    public static let tag = "loom-override-v1"
    public static let keyLength = 32

    private let fetch: () -> Data?
    private let lock = NSLock()
    private var key: Data?

    public init(key: @escaping () -> Data?) {
        self.fetch = key
    }

    private func currentKey() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let key { return key }
        guard let fetched = fetch(), fetched.count >= LoomOverrideSigner.keyLength else { return nil }
        key = fetched
        return fetched
    }

    public func signature(fileName: String, data: Data) -> Data? {
        currentKey().map { LoomOverrideSigner.mac(key: $0, fileName: fileName, data: data) }
    }

    public func verify(fileName: String, data: Data, sidecar: Data) -> LoomOverrideSignature {
        guard let stored = LoomOverrideSigner.decode(sidecar) else { return .mismatch }
        guard let expected = signature(fileName: fileName, data: data) else { return .noKey }
        return LoomOverrideSigner.equal(stored, expected) ? .signed : .mismatch
    }

    public static func mac(key: Data, fileName: String, data: Data) -> Data {
        let name = Data(fileName.utf8)
        let header = Data("\(tag)\n\(name.count)\n".utf8) + name + Data([10])
        #if canImport(CryptoKit)
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: key))
        hmac.update(data: header)
        hmac.update(data: data)
        return Data(hmac.finalize())
        #else
        return Data(LoomSHA256.hmac(key: Array(key), message: Array(header + data)))
        #endif
    }

    public static func encode(_ signature: Data) -> Data {
        Data((signature.map { String(format: "%02x", $0) }.joined() + "\n").utf8)
    }

    public static func decode(_ sidecar: Data) -> Data? {
        let text = String(decoding: sidecar.prefix(256), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count == LoomSHA256.digestLength * 2 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(LoomSHA256.digestLength)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        return Data(out)
    }

    package static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}
