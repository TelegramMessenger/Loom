import Foundation
import LoomWireBytes

enum TiledCompression {
    static func inflate(_ input: Data, expected: Int) -> [UInt8]? {
        guard !input.isEmpty, expected > 0 else { return nil }
        return LoomInflater.zlib(Array(input), expected: expected)
    }

    static func gunzip(_ input: Data, expected: Int) -> [UInt8]? {
        guard expected > 0, expected <= Int(UInt32.max), input.count >= 20, input.count <= Int(UInt32.max),
              input.prefix(3).elementsEqual([0x1f, 0x8b, 8]) else { return nil }
        let flags = input[input.startIndex + 3]
        let trailer = input.endIndex - 8
        guard flags & 0xe0 == 0,
              LoomWireBytes.word(input, at: trailer + 4, as: UInt32.self) == expected else { return nil }
        var cursor = input.startIndex + 10
        if flags & 4 != 0 {
            guard trailer - cursor >= 2 else { return nil }
            let length = Int(LoomWireBytes.word(input, at: cursor, as: UInt16.self))
            cursor += 2
            guard length <= trailer - cursor else { return nil }
            cursor += length
        }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            guard let end = input[cursor..<trailer].firstIndex(of: 0) else { return nil }
            cursor = end + 1
        }
        if flags & 2 != 0 {
            guard trailer - cursor >= 2 else { return nil }
            let check = UInt16(truncatingIfNeeded: LoomInflater.crc32(Array(input[..<cursor])[...]))
            guard LoomWireBytes.word(input, at: cursor, as: UInt16.self) == check else { return nil }
            cursor += 2
        }
        guard trailer - cursor >= 2,
              let output = LoomInflater.raw(Array(input[cursor..<trailer])[...], expected: expected),
              LoomInflater.crc32(output[...]) == LoomWireBytes.word(input, at: trailer, as: UInt32.self) else { return nil }
        return output
    }
}
