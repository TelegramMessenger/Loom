import Foundation
@testable import Loom3D

private let domains = ["smoke", "terrain", "primitives", "particles", "rules", "rig"]

struct CompareError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

private func write(_ data: Data, to output: FileHandle) throws {
    if #available(macOS 10.15.4, iOS 13.4, tvOS 13.4, watchOS 6.2, *) {
        try output.write(contentsOf: data)
    } else {
        output.write(data)
    }
}

struct CompareWriter {
    private static let chunkSize = 64 * 1024
    private let output = FileHandle.standardOutput
    private var buffer = Data("LTP1".utf8)
    fileprivate var domain = ""
    fileprivate var fields = 0

    private mutating func appendWord(_ value: UInt32) {
        buffer.append(UInt8(truncatingIfNeeded: value))
        buffer.append(UInt8(truncatingIfNeeded: value >> 8))
        buffer.append(UInt8(truncatingIfNeeded: value >> 16))
        buffer.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    private mutating func flush() throws {
        try write(buffer, to: output)
        buffer.removeAll(keepingCapacity: true)
    }

    fileprivate mutating func finish() throws {
        buffer.append(contentsOf: [0, 0, 0, 0, 0, 0])
        try flush()
    }

    mutating func words(_ name: String, _ words: some Collection<UInt32>) throws {
        let label = "\(domain).\(name)".utf8
        guard !name.isEmpty, let length = UInt16(exactly: label.count),
              let count = UInt32(exactly: words.count) else {
            throw CompareError("Invalid name or size for field \(name)")
        }
        buffer.append(UInt8(truncatingIfNeeded: length))
        buffer.append(UInt8(truncatingIfNeeded: length >> 8))
        appendWord(count)
        buffer.append(contentsOf: label)
        if buffer.count >= Self.chunkSize { try flush() }
        for value in words {
            appendWord(value)
            if buffer.count >= Self.chunkSize { try flush() }
        }
        fields += 1
    }

    mutating func word(_ name: String, _ value: UInt32) throws {
        try words(name, [value])
    }

    mutating func floats(_ name: String, _ values: some Collection<Float>) throws {
        try words(name, values.lazy.map(\.bitPattern))
    }

    mutating func mesh(_ name: String, _ mesh: MeshData) throws {
        try floats("\(name).vertices.x", mesh.vertices.lazy.map(\.x))
        try floats("\(name).vertices.y", mesh.vertices.lazy.map(\.y))
        try floats("\(name).vertices.z", mesh.vertices.lazy.map(\.z))
        try words("\(name).vertices.normal", mesh.vertices.lazy.map(\.normal))
        try words("\(name).vertices.color", mesh.vertices.lazy.map(\.color))
        try words("\(name).indices", mesh.indices)
        try floats("\(name).lo", [mesh.lo.x, mesh.lo.y, mesh.lo.z])
        try floats("\(name).hi", [mesh.hi.x, mesh.hi.y, mesh.hi.z])
    }
}

struct CompareRNG {
    fileprivate var state: UInt32 = 0xfa41_8e39

    mutating func nextUInt32() -> UInt32 {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        return state
    }

    mutating func unitFloat() -> Float {
        Float(nextUInt32() >> 8) * (1 / 16_777_216)
    }
}

private func smoke(_ writer: inout CompareWriter, _ rng: inout CompareRNG) throws {
    let plane = Primitives.plane()
    try writer.mesh("plane", plane)
    try writer.word("plane.triangles", UInt32(plane.triangles))
    try writer.word("plane.valid", plane.isValidForUpload ? 1 : 0)
    var signedZeros = MeshData()
    signedZeros.quad(SIMD3(-0.0, 0.0, 0.5), SIMD3(0.0, -0.0, 0.5),
                     SIMD3(-0.0, 0.0, -0.5), SIMD3(0.0, -0.0, -0.5),
                     SIMD3(0.5, -0.5, -1.5), (10, 20, 30, 40), flip: true)
    signedZeros.computeBounds()
    try writer.mesh("signed-zeros", signedZeros)
    try writer.words("rng.words", (0..<4).map { _ in rng.nextUInt32() })
    try writer.floats("rng.floats", (0..<4).map { _ in rng.unitFloat() })
}

private func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    let selected: [String]
    if args.isEmpty {
        selected = domains
    } else {
        guard args.count == 2, args[0] == "--domain", domains.contains(args[1]) else {
            throw CompareError("Usage: swift-compare [--domain DOMAIN]")
        }
        selected = [args[1]]
    }
    var writer = CompareWriter()
    for domain in selected {
        var rng = CompareRNG()
        writer.domain = domain
        let before = writer.fields
        switch domain {
        case "smoke": try smoke(&writer, &rng)
        case "terrain": try writeTerrain(&writer, &rng)
        case "primitives": try writePrimitives(&writer, &rng)
        case "particles": try writeParticles(&writer, &rng)
        case "rules": try writeRules(&writer, &rng)
        case "rig": try writeRig(&writer, &rng)
        default: throw CompareError("Unknown domain \(domain)")
        }
        guard writer.fields > before else {
            throw CompareError("No fields for domain \(domain)")
        }
    }
    try writer.finish()
}

do {
    try run()
} catch {
    try? write(Data("\(error)\n".utf8), to: .standardError)
    exit(1)
}
