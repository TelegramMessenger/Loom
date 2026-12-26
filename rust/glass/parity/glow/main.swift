import Foundation
import LoomCore

func appendWord(_ value: UInt64, to output: inout Data) {
    for shift in stride(from: 0, to: 64, by: 8) {
        output.append(UInt8(truncatingIfNeeded: value >> shift))
    }
}

func appendBytes(_ bytes: some Collection<UInt8>, to output: inout Data) {
    appendWord(UInt64(bytes.count), to: &output)
    output.append(contentsOf: bytes)
}

var output = Data()
appendWord(UInt64(MetalGlassGlowTables.noiseSide), to: &output)
appendBytes(MetalGlassGlowTables.noise, to: &output)
appendWord(UInt64(MetalGlassGlowTables.shadows.count), to: &output)
for shadow in MetalGlassGlowTables.shadows {
    for field in [shadow.offset, shadow.side, shadow.left, shadow.top] {
        appendWord(UInt64(field), to: &output)
    }
    appendWord(shadow.baseSide.bitPattern, to: &output)
}
appendBytes(MetalGlassGlowTables.shadowTexels, to: &output)

var cases = [
    [], [""], ["TWFu"], ["T", "Q", "=="], ["", "T", "W", "", "E="],
    ["AA=/"], ["YQ===="], ["==", "=="], ["AA==AAAA"], ["AAé="],
    ["AA\n="], ["AA\t="], ["A A="], ["AA\u{0}="], ["AAAA====AAAA"],
]
let alphabet = Array("A+/=!".utf8)
for length in 1...6 {
    let count = (0..<length).reduce(1) { count, _ in count * alphabet.count }
    for index in 0..<count {
        var index = index
        let text = (0..<length).map { _ in
            let byte = alphabet[index % alphabet.count]
            index /= alphabet.count
            return byte
        }
        cases.append([String(decoding: text, as: UTF8.self)])
    }
}

var state: UInt32 = 0x5EED_2026
func next() -> UInt32 {
    state = state &* 1_664_525 &+ 1_013_904_223
    return state
}

func split(_ bytes: [UInt8]) -> [String] {
    var parts: [String] = []
    var offset = 0
    while offset < bytes.count {
        let end = min(offset + Int(next() % 17) + 1, bytes.count)
        parts.append(String(decoding: bytes[offset..<end], as: UTF8.self))
        offset = end
    }
    return parts
}

for size in [0, 1, 2, 3, 4, 7, 8, 63, 64, 65, 255, 256, 257] + (0..<1024).map({ _ in Int(next() % 258) }) {
    let data = Data((0..<size).map { _ in UInt8(truncatingIfNeeded: next() >> 24) })
    var encoded = Array(data.base64EncodedString().utf8)
    cases.append(split(encoded))
    if !encoded.isEmpty {
        let index = Int(next() % UInt32(encoded.count))
        encoded[index] = alphabet[Int(next() % UInt32(alphabet.count))]
        cases.append(split(encoded))
    }
}

appendWord(UInt64(cases.count), to: &output)
for parts in cases {
    appendWord(UInt64(parts.count), to: &output)
    for part in parts {
        appendBytes(part.utf8, to: &output)
    }
    if let decoded = Data(base64Encoded: parts.joined()) {
        appendBytes(decoded, to: &output)
    } else {
        appendWord(UInt64.max, to: &output)
    }
}

try FileHandle.standardOutput.write(contentsOf: output)
