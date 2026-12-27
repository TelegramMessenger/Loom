import CLoomBridge
import LoomBridge

public struct LoomInflater {
    public static func zlib(_ input: [UInt8], expected: Int) -> [UInt8]? {
        unpacked(input, expected, LOOM_WIRE_BYTES_ZLIB)
    }

    public static func raw(_ input: ArraySlice<UInt8>, expected: Int) -> [UInt8]? {
        unpacked(Array(input), expected, LOOM_WIRE_BYTES_DEFLATE)
    }

    public static func adler32(_ bytes: [UInt8]) -> UInt32 {
        UInt32(checksum(bytes, bytes.indices, LOOM_WIRE_BYTES_ADLER32))
    }

    public static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 { crc32(Array(bytes), 0..<bytes.count) }

    public static func crc32(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 {
        UInt32(checksum(bytes, range, LOOM_WIRE_BYTES_CRC32))
    }
}

public struct LoomZstandard {
    public static func frames(_ input: ArraySlice<UInt8>, expected: Int) -> [UInt8]? {
        unpacked(Array(input), expected, LOOM_WIRE_BYTES_ZSTANDARD)
    }
}

enum XXHash64 {
    static func digest(_ bytes: [UInt8], _ range: Range<Int>) -> UInt64 { checksum(bytes, range, LOOM_WIRE_BYTES_XXHASH64) }
}

private func unpacked(_ input: [UInt8], _ expected: Int, _ kind: UInt32) -> [UInt8]? {
    guard expected >= 0 else { return nil }
    guard expected <= input.count * 16 + 1 << 17 else {
        return try? loom_wire_bytes_unpack(kind, input, input.count, expected).bytes()
    }
    let room = Int(LOOM_WIRE_BYTES_ROOM)
    var output = [UInt8](repeating: 0, count: expected + room)
    guard loom_wire_bytes_unpack_into(kind, input, input.count, &output, output.count) == LOOM_BRIDGE_DONE else { return nil }
    output.removeLast(room)
    return output
}

private func checksum(_ bytes: [UInt8], _ range: Range<Int>, _ kind: UInt32) -> UInt64 {
    var sum: UInt64 = 0
    let state = loom_wire_bytes_checksum(kind, bytes, bytes.count, range.lowerBound, range.upperBound, &sum)
    precondition(state == LOOM_BRIDGE_DONE)
    return sum
}
