import CLoomBridge

package enum LoomWireSHA256 {
    package static let digestLength = 32
    package static let blockLength = 64

    package struct Hasher {
        private var state = LoomWireSHA256State()

        package init() {
            let status = loom_wire_sha256_init(&state)
            precondition(status == LOOM_BRIDGE_DONE)
        }

        package mutating func update<C: Collection>(_ bytes: C) where C.Element == UInt8 {
            let input = Array(bytes)
            let status = loom_wire_sha256_update(&state, input, input.count)
            precondition(status == LOOM_BRIDGE_DONE)
        }

        package func finalize() -> [UInt8] {
            var output = [UInt8](repeating: 0, count: digestLength)
            let status = loom_wire_sha256_finish(state, &output, output.count)
            precondition(status == LOOM_BRIDGE_DONE)
            return output
        }
    }

    package static func hmac(key: [UInt8], message: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: digestLength)
        let status = loom_wire_sha256_hmac(key, key.count, message, message.count, &output, output.count)
        precondition(status == LOOM_BRIDGE_DONE)
        return output
    }

    package static func digest<C: Collection>(_ message: C) -> [UInt8] where C.Element == UInt8 {
        let input = Array(message)
        var output = [UInt8](repeating: 0, count: digestLength)
        let status = loom_wire_sha256_digest(input, input.count, &output, output.count)
        precondition(status == LOOM_BRIDGE_DONE)
        return output
    }
}
