import Foundation
import LoomWireBytes

struct GLTFMeshopt {
    enum Mode: String {
        case attributes = "ATTRIBUTES"
        case triangles = "TRIANGLES"
        case indices = "INDICES"
    }

    enum Filter: String {
        case none = "NONE"
        case octahedral = "OCTAHEDRAL"
        case quaternion = "QUATERNION"
        case exponential = "EXPONENTIAL"
        case color = "COLOR"
    }

    static let extensions = ["KHR_meshopt_compression", "EXT_meshopt_compression"]

    let count: Int
    let stride: Int
    let mode: Mode
    let filter: Filter

    init?(count: Int, stride: Int, mode: Mode, filter: Filter) {
        guard count >= 1 else { return nil }
        switch mode {
        case .attributes:
            guard stride >= 4, stride <= 256, stride % 4 == 0 else { return nil }
        case .triangles:
            guard stride == 2 || stride == 4, count % 3 == 0, filter == .none else { return nil }
        case .indices:
            guard stride == 2 || stride == 4, filter == .none else { return nil }
        }
        switch filter {
        case .none, .exponential: break
        case .octahedral, .color: guard stride == 4 || stride == 8 else { return nil }
        case .quaternion: guard stride == 8 else { return nil }
        }
        self.count = count
        self.stride = stride
        self.mode = mode
        self.filter = filter
    }

    static func properties(_ object: JObject) -> JObject? {
        guard let all = J.object(object["extensions"]) else { return nil }
        for name in extensions {
            if let found = J.object(all[name]) { return found }
        }
        return nil
    }

    func decode(_ data: Data) -> Data? {
        guard lengths.contains(data.count) else { return nil }
        var out = Data()
        switch mode {
        case .attributes:
            guard var words = GLTFMeshoptAttributes(data, count: count, stride: stride)?.words() else { return nil }
            apply(to: &words)
            LoomWireBytes.appendWords(words, to: &out)
        case .triangles:
            var reader = GLTFMeshoptIndices([UInt8](data), header: 0xE1, tail: 16)
            guard let indices = reader?.triangles(count / 3) else { return nil }
            append(indices, to: &out)
        case .indices:
            var reader = GLTFMeshoptIndices([UInt8](data), header: 0xD1, tail: 4)
            guard let indices = reader?.sequence(count) else { return nil }
            append(indices, to: &out)
        }
        return out
    }

    private var lengths: ClosedRange<Int> {
        switch mode {
        case .attributes:
            let blocks = (count - 1) / GLTFMeshoptAttributes.blockCount(stride: stride) + 1
            return 1 + 24 + blocks * (stride / 4) ... 1 + 320 + 26 * stride * ((count - 1) / 16 + 1)
        case .triangles: return 1 + count / 3 + 16 ... 1 + count / 3 * 17 + 16
        case .indices: return 1 + count + 4 ... 1 + count * 5 + 4
        }
    }

    private func append(_ indices: [UInt32], to out: inout Data) {
        if stride == 4 {
            LoomWireBytes.appendWords(indices, to: &out)
        } else {
            LoomWireBytes.appendWords(indices.map { UInt16(truncatingIfNeeded: $0) }, to: &out)
        }
    }

    private func apply(to words: inout [UInt32]) {
        switch (filter, stride) {
        case (.none, _): break
        case (.octahedral, 4): for i in words.indices { words[i] = Self.octahedral(words[i]) }
        case (.octahedral, _): Self.eachPair(&words, Self.octahedral)
        case (.quaternion, _): Self.eachPair(&words, Self.quaternion)
        case (.exponential, _): for i in words.indices { words[i] = Self.exponential(words[i]) }
        case (.color, 4): for i in words.indices { words[i] = Self.color(words[i]) }
        case (.color, _): Self.eachPair(&words, Self.color)
        }
    }

    @inline(__always)
    private static func eachPair(_ words: inout [UInt32], _ change: (UInt32, UInt32) -> (UInt32, UInt32)) {
        for i in Swift.stride(from: 0, to: words.count, by: 2) {
            (words[i], words[i + 1]) = change(words[i], words[i + 1])
        }
    }

    @inline(__always)
    private static func signedByte(_ word: UInt32, _ shift: UInt32) -> Int32 {
        Int32(bitPattern: word &<< (24 &- shift)) &>> 24
    }

    @inline(__always)
    private static func signedHalves(_ word: UInt32) -> (Int32, Int32) {
        (Int32(bitPattern: word &<< 16) &>> 16, Int32(bitPattern: word) &>> 16)
    }

    @inline(__always)
    private static func halves(_ low: Int32, _ high: Int32) -> UInt32 {
        UInt32(bitPattern: low) & 0xFFFF | UInt32(bitPattern: high) &<< 16
    }

    @inline(__always)
    private static func nearest(_ value: Float) -> Int32 {
        Int32(value + 12_582_912 - 12_582_912)
    }

    @inline(__always)
    private static func direction(_ u: Int32, _ v: Int32, one: Int32, scale: Float) -> (Int32, Int32, Int32) {
        var x = Float(u), y = Float(v)
        let z = Float(one) - x.magnitude - y.magnitude
        let fold = min(z, 0)
        x += x < 0 ? -fold : fold
        y += y < 0 ? -fold : fold
        let length = (y * y + z * z + x * x).squareRoot()
        guard length > 0 else { return (0, 0, 0) }
        let unit = scale / length
        return (nearest(x * unit), nearest(y * unit), nearest(z * unit))
    }

    private static func octahedral(_ word: UInt32) -> UInt32 {
        let (x, y, z) = direction(signedByte(word, 0), signedByte(word, 8), one: signedByte(word, 16), scale: 127)
        return UInt32(bitPattern: x) & 0xFF | (UInt32(bitPattern: y) & 0xFF) &<< 8
            | (UInt32(bitPattern: z) & 0xFF) &<< 16 | word & 0xFF00_0000
    }

    private static func octahedral(_ low: UInt32, _ high: UInt32) -> (UInt32, UInt32) {
        let (u, v) = signedHalves(low)
        let (x, y, z) = direction(u, v, one: signedHalves(high).0, scale: 32767)
        return (halves(x, y), UInt32(bitPattern: z) & 0xFFFF | high & 0xFFFF_0000)
    }

    private static func quaternion(_ low: UInt32, _ high: UInt32) -> (UInt32, UInt32) {
        let (a, b) = signedHalves(low)
        let (c, last) = signedHalves(high)
        let one = Float(last | 3), x = Float(a), y = Float(b), z = Float(c)
        let scale = Float(32767 * 0.5.squareRoot()) / one
        let w = max(2 * one * one - (y * y + z * z + x * x), 0).squareRoot()
        let parts = (nearest(x * scale), nearest(y * scale), nearest(z * scale), nearest(w * scale))
        switch last & 3 {
        case 0: return (halves(parts.3, parts.0), halves(parts.1, parts.2))
        case 1: return (halves(parts.2, parts.3), halves(parts.0, parts.1))
        case 2: return (halves(parts.1, parts.2), halves(parts.3, parts.0))
        default: return (halves(parts.0, parts.1), halves(parts.2, parts.3))
        }
    }

    private static func exponential(_ word: UInt32) -> UInt32 {
        let exponent = Int32(bitPattern: word) &>> 24
        let mantissa = Int32(bitPattern: word &<< 8) &>> 8
        let power = exponent >= -126 ? UInt32(exponent + 127) &<< 23 : UInt32(1) &<< UInt32(149 + exponent)
        return (Float(bitPattern: power) * Float(mantissa)).bitPattern
    }

    @inline(__always)
    private static func rgba(_ luma: Int32, _ orange: Int32, _ green: Int32, _ alpha: Int32, most: Float) -> (UInt32, UInt32, UInt32, UInt32) {
        guard alpha > 0 else { return (0, 0, 0, 0) }
        let ones = Int32(bitPattern: UInt32.max &>> UInt32(alpha.leadingZeroBitCount))
        let opacity = alpha & (ones &>> 1)
        let scale = most / Float(ones)
        func part(_ value: Int32) -> UInt32 { UInt32(bitPattern: nearest(min(max(Float(value) * scale, 0), most))) }
        return (part(luma + orange - green), part(luma + green), part(luma - orange - green), part(opacity &<< 1 | opacity & 1))
    }

    private static func color(_ word: UInt32) -> UInt32 {
        let (r, g, b, a) = rgba(Int32(word & 0xFF), signedByte(word, 8), signedByte(word, 16), Int32(word &>> 24), most: 255)
        return r | g &<< 8 | b &<< 16 | a &<< 24
    }

    private static func color(_ low: UInt32, _ high: UInt32) -> (UInt32, UInt32) {
        let (r, g, b, a) = rgba(Int32(low & 0xFFFF), signedHalves(low).1, signedHalves(high).0, Int32(high &>> 16), most: 65535)
        return (r | g &<< 16, b | a &<< 16)
    }
}
