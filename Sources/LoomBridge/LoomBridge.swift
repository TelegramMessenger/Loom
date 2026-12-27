import CLoomBridge

public enum LoomBridgeError: Error {
    case refused, failed
}

public final class LoomBridgeObject: Sendable {
    public let id: UInt64

    public init(_ answer: LoomBridgeAnswer) throws {
        guard answer.state == LOOM_BRIDGE_DONE else { throw answer.state == LOOM_BRIDGE_REFUSED ? LoomBridgeError.refused : .failed }
        id = answer.id
    }

    deinit { _ = loom_bridge_free(id) }

    @inlinable
    public func use<R>(_ call: (UInt64) throws -> R) rethrows -> R {
        try withExtendedLifetime(self) { try call(id) }
    }
}

extension LoomBridgeAnswer {
    public func bytes() throws -> [UInt8] {
        let kept = try LoomBridgeObject(self)
        var bytes = [UInt8](repeating: 0, count: length)
        guard withExtendedLifetime(kept, { loom_bridge_read(kept.id, &bytes, bytes.count) }) else { throw LoomBridgeError.failed }
        return bytes
    }

    public func numbers() throws -> [UInt32] {
        let kept = try LoomBridgeObject(self)
        var numbers = [UInt32](repeating: 0, count: length / 4)
        guard withExtendedLifetime(kept, { loom_bridge_read_numbers(kept.id, &numbers, numbers.count) }) else { throw LoomBridgeError.failed }
        return numbers
    }
}
