import Foundation

public enum LoomBase64 {
    public static func decode(_ source: String) -> Data? {
        let source = Array(source.utf8), count = source.count
        guard count % 4 == 0 else { return nil }
        guard count > 0 else { return Data() }
        let padding = source[count - 1] != 61 ? 0 : source[count - 2] == 61 ? 2 : 1
        let digits = digits, wrong: UInt32 = 0x80, whole = count - 4
        var output = [UInt8](repeating: 0, count: count / 4 * 3)
        var place = 0
        var seen: UInt32 = 0
        for index in stride(from: 0, to: whole, by: 4) {
            let first = digits[Int(source[index])], second = digits[Int(source[index &+ 1])]
            let third = digits[Int(source[index &+ 2])], fourth = digits[Int(source[index &+ 3])]
            seen |= first | second | third | fourth
            let bits = first &<< 18 | second &<< 12 | third &<< 6 | fourth
            output[place] = UInt8(truncatingIfNeeded: bits &>> 16)
            output[place &+ 1] = UInt8(truncatingIfNeeded: bits &>> 8)
            output[place &+ 2] = UInt8(truncatingIfNeeded: bits)
            place &+= 3
        }
        var bits: UInt32 = 0
        for index in 0..<4 {
            let digit = index < 4 - padding ? digits[Int(source[whole + index])] : 0
            seen |= digit
            bits = bits << 6 | digit
        }
        guard seen < wrong, padding == 0 || bits & (padding == 1 ? 0xFF : 0xFFFF) == 0 else { return nil }
        output[place] = UInt8(truncatingIfNeeded: bits >> 16)
        output[place + 1] = UInt8(truncatingIfNeeded: bits >> 8)
        output[place + 2] = UInt8(truncatingIfNeeded: bits)
        return Data(output.prefix(output.count - padding))
    }

    private static let digits: [UInt32] = {
        var table = [UInt32](repeating: 0x80, count: 256)
        for (value, byte) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated() { table[Int(byte)] = UInt32(value) }
        return table
    }()
}
