import CLoomBridge
import Foundation

public enum LoomBase64 {
    public static func decode(_ source: String) -> Data? {
        let bytes = source.utf8, count = bytes.count
        guard count % 4 == 0 else { return nil }
        guard count > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: count / 4 * 3)
        guard loom_wire_bytes_unpack_into(LOOM_WIRE_BYTES_BASE64, source, count, &output, output.count) == LOOM_BRIDGE_DONE else { return nil }
        let padding = bytes.last != 61 ? 0 : bytes.dropLast().last == 61 ? 2 : 1
        return Data(bytes: output, count: output.count - padding)
    }
}
