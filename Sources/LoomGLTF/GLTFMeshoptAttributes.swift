import Foundation
import LoomWireBytes

struct GLTFMeshoptAttributes {
    private static let everyByte: UInt64 = 0x0101_0101_0101_0101
    private static let sizes = [[0, 1, 2, 4], [1, 2, 4, 8], [0, 2, 4, 8]]

    private let input: [UInt32]
    private let count: Int
    private let channels: Int
    private let hasControls: Bool
    private let tail: Int
    private let end: Int
    private var position = 1

    static func blockCount(stride: Int) -> Int { min((8192 / stride) & ~15, 256) }

    init?(_ data: Data, count: Int, stride: Int) {
        guard let header = data.first, header == 0xA0 || header == 0xA1 else { return nil }
        self.count = count
        channels = stride / 4
        hasControls = header == 0xA1
        let tailLength = hasControls ? stride + channels : stride
        tail = data.count - tailLength
        end = data.count - max(tailLength, hasControls ? 24 : 32)
        guard end >= position else { return nil }
        let padded = data + Data(count: 12 - data.count % 4)
        input = LoomWireBytes.words32(padded, in: padded.startIndex..<padded.endIndex)
    }

    consuming func words() -> [UInt32]? {
        var previous = (0..<channels).map { UInt32(truncatingIfNeeded: eight(at: tail + $0 * 4)) }
        let modes = (0..<channels).map { hasControls ? byte(at: tail + channels * 4 + $0) : 0 }
        guard modes.allSatisfy({ $0 < 2 || $0 & 15 == 2 }) else { return nil }
        var out = [UInt32](repeating: 0, count: count * channels)
        var planes = [UInt64](repeating: 0, count: 128)
        let blockCount = Self.blockCount(stride: channels * 4)
        for start in stride(from: 0, to: count, by: blockCount) {
            let elements = min(count - start, blockCount)
            let controls = position
            if hasControls {
                position += channels
                guard position <= end else { return nil }
            }
            for channel in 0..<channels {
                let control = hasControls ? byte(at: controls + channel) : 0
                for plane in 0..<4 {
                    let kind = hasControls ? Int(control &>> UInt8(plane * 2)) & 3 : 4
                    guard read(&planes, plane: plane, elements: elements, kind: kind) else { return nil }
                }
                previous[channel] = Self.join(planes, elements: elements, mode: modes[channel], from: previous[channel],
                                              into: &out, at: start * channels + channel, step: channels)
            }
        }
        return position == end ? out : nil
    }

    @inline(__always)
    private func byte(at index: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: input[index / 4] &>> UInt32(index % 4 * 8))
    }

    @inline(__always)
    private func eight(at index: Int) -> UInt64 {
        let word = index &>> 2, shift = UInt64(index & 3) &* 8
        return (UInt64(input[word]) | UInt64(input[word &+ 1]) &<< 32) &>> shift | (UInt64(input[word &+ 2]) &<< 1) &<< (63 &- shift)
    }

    private mutating func read(_ planes: inout [UInt64], plane: Int, elements: Int, kind: Int) -> Bool {
        if kind == 2 {
            for half in 0..<(elements + 7) / 8 { planes[half * 4 + plane] = 0 }
            return true
        }
        if kind == 3 {
            guard elements <= end - position else { return false }
            for half in 0..<(elements + 7) / 8 { planes[half * 4 + plane] = eight(at: position + half * 8) }
            position += elements
            return true
        }
        let sizes = Self.sizes[kind == 4 ? 2 : kind]
        let groups = (elements + 15) / 16
        var header = position
        position += (groups + 3) / 4
        for group in 0..<groups {
            guard position <= end else { return false }
            let size = sizes[Int(byte(at: header) &>> UInt8(group % 4 * 2)) & 3]
            if group % 4 == 3 { header += 1 }
            (planes[group * 8 + plane], planes[group * 8 + 4 + plane]) = deltas(bits: size)
        }
        return position <= end
    }

    @inline(__always)
    private mutating func deltas(bits: Int) -> (UInt64, UInt64) {
        let packed = eight(at: position)
        position += bits * 2
        switch bits {
        case 0: return (0, 0)
        case 1:
            func spread(_ value: UInt64) -> UInt64 {
                ((value & 0xFF) &* Self.everyByte & 0x8040_2010_0804_0201 &+ 0x7F7F_7F7F_7F7F_7F7F) &>> 7 & Self.everyByte
            }
            let low = spread(packed), high = spread(packed &>> 8)
            return (escaped(low, low, 1), escaped(high, high, 1))
        case 2:
            func spread(_ value: UInt64) -> UInt64 {
                var value = value & 0xFFFF
                value = (value | value &<< 24) & 0x0000_00FF_0000_00FF
                value = (value | value &<< 12) & 0x000F_000F_000F_000F
                return value &>> 2 & 0x0003_0003_0003_0003 | (value & 0x0003_0003_0003_0003) &<< 8
            }
            let swapped = Self.nibblesSwapped(packed)
            let low = spread(swapped), high = spread(swapped &>> 16)
            return (escaped(low, low & low &>> 1, 3), escaped(high, high & high &>> 1, 3))
        case 4:
            func spread(_ value: UInt64) -> UInt64 {
                var value = value & 0xFFFF_FFFF
                value = (value | value &<< 16) & 0x0000_FFFF_0000_FFFF
                value = (value | value &<< 8) & 0x00FF_00FF_00FF_00FF
                return (value | value &<< 4) & 0x0F0F_0F0F_0F0F_0F0F
            }
            let swapped = Self.nibblesSwapped(packed)
            let low = spread(swapped), high = spread(swapped &>> 32)
            let lowPairs = low & low &>> 1, highPairs = high & high &>> 1
            return (escaped(low, lowPairs & lowPairs &>> 2, 15), escaped(high, highPairs & highPairs &>> 2, 15))
        default: return (packed, eight(at: position - 8))
        }
    }

    @inline(__always)
    private static func nibblesSwapped(_ value: UInt64) -> UInt64 {
        (value & 0x0F0F_0F0F_0F0F_0F0F) &<< 4 | value &>> 4 & 0x0F0F_0F0F_0F0F_0F0F
    }

    @inline(__always)
    private mutating func escaped(_ lanes: UInt64, _ marks: UInt64, _ escape: UInt64) -> UInt64 {
        var marks = marks & Self.everyByte
        if marks == 0 { return lanes }
        var lanes = lanes
        var values = eight(at: position)
        position += marks.nonzeroBitCount
        while marks != 0 {
            lanes ^= (values & 0xFF ^ escape) &<< UInt64(marks.trailingZeroBitCount)
            values &>>= 8
            marks &= marks &- 1
        }
        return lanes
    }

    private static func join(
        _ planes: [UInt64], elements: Int, mode: UInt8, from first: UInt32, into out: inout [UInt32], at start: Int, step: Int
    ) -> UInt32 {
        switch mode {
        case 0:
            return walk(planes, elements, first, &out, start, step) { previous, delta in
                let change = (delta &>> 1) & 0x7F7F_7F7F ^ (delta & 0x0101_0101) &* 255
                return (previous & 0x7F7F_7F7F) &+ (change & 0x7F7F_7F7F) ^ (previous ^ change) & 0x8080_8080
            }
        case 1:
            return walk(planes, elements, first, &out, start, step) { previous, delta in
                let change = (delta &>> 1) & 0x7FFF_7FFF ^ (delta & 0x0001_0001) &* 65535
                return (previous & 0x7FFF_7FFF) &+ (change & 0x7FFF_7FFF) ^ (previous ^ change) & 0x8000_8000
            }
        default:
            let turn = UInt32(mode &>> 4)
            return walk(planes, elements, first, &out, start, step) { previous, delta in
                previous ^ (delta &>> turn | delta &<< (32 &- turn))
            }
        }
    }

    @inline(__always)
    private static func walk(
        _ planes: [UInt64], _ elements: Int, _ first: UInt32, _ out: inout [UInt32], _ start: Int, _ step: Int,
        _ next: (UInt32, UInt32) -> UInt32
    ) -> UInt32 {
        var previous = first
        var target = start
        for half in 0..<(elements + 7) / 8 {
            var a = planes[half * 4], b = planes[half * 4 + 1], c = planes[half * 4 + 2], d = planes[half * 4 + 3]
            for _ in 0..<min(8, elements - half * 8) {
                let delta = a & 0xFF | (b & 0xFF) &<< 8 | (c & 0xFF) &<< 16 | (d & 0xFF) &<< 24
                previous = next(previous, UInt32(truncatingIfNeeded: delta))
                out[target] = previous
                target += step
                a &>>= 8
                b &>>= 8
                c &>>= 8
                d &>>= 8
            }
        }
        return previous
    }
}
