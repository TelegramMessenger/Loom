import CLoomHost
import Foundation

enum HostSecretCalls {
    private static let lock = NSLock()

    static func perform(_ operation: UInt32, _ arguments: [Data]) -> [Data]? {
        lock.withLock {
            defer { loom_secrets_finish() }
            for argument in arguments { loom_secrets_give([UInt8](argument), argument.count) }
            guard loom_secrets_call(operation) else { return nil }
            var results: [Data] = []
            for index in 0..<loom_secrets_count() {
                var bytes = [UInt8](repeating: 0, count: loom_secrets_size(index))
                guard loom_secrets_take(index, &bytes, bytes.count) else { return nil }
                results.append(Data(bytes))
            }
            return results
        }
    }
}
