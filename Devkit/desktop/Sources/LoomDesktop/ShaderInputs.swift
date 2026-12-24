import CLoomHost
import Foundation
import LoomCore

struct ShaderInput: Equatable {
    enum Source: Hashable {
        case asset(String)
        case noise(UInt32, Int, Int)
        case values([Float], Int, Int)
    }

    private static let wraps = ["clamp", "repeat", "mirror", "zero"]

    let source: Source?
    let wrap: UInt32
    let linear: Bool

    private init?(_ value: Value) {
        guard case let .record(fields) = value, let wrap = Self.wraps.firstIndex(of: fields["wrap"]?.asString ?? "clamp") else { return nil }
        let filter = fields["filter"]?.asString ?? "linear"
        guard ["linear", "nearest", "trilinear"].contains(filter) else { return nil }
        func side(_ name: String) -> Int { fields[name]?.asDouble.flatMap(Int.init(exactly:)) ?? 0 }
        let width = side("width"), height = side("height"), fits = ShaderInput.accepts(width, height)
        self.wrap = UInt32(wrap)
        linear = filter != "nearest" && fields["values"] == nil
        if let list = fields["values"]?.asList {
            let numbers = list.compactMap(\.asFiniteFloat)
            guard fits, list.count <= 65_536, numbers.count == list.count, list.count == width * height else { return nil }
            source = .values(numbers, width, height)
        } else if let seed = fields["noise"] {
            guard fits, let seed = seed.asDouble.flatMap(UInt32.init(exactly:)) else { return nil }
            source = .noise(seed, width, height)
        } else {
            source = fields["asset"]?.asString.map(Source.asset)
        }
    }

    static func accepts(_ width: Int, _ height: Int) -> Bool {
        (1...2048).contains(width) && (1...2048).contains(height) && width * height <= 1_048_576
    }

    static func list(_ value: Value) -> [ShaderInput] {
        guard let items = value.asList, items.count <= 2 else { return [] }
        let inputs = items.compactMap(ShaderInput.init)
        return inputs.count == items.count ? inputs : []
    }
}

struct BoundInput: Equatable {
    let texture: UInt32
    let wrap: UInt32
    let linear: Bool
}

final class ShaderTextures {
    private enum Key: Hashable {
        case made(ShaderInput.Source)
        case image(UInt32, UInt32)
    }

    private struct Parsed {
        let value: Value
        let inputs: [ShaderInput]
        var turn: Int
    }

    private var parsed: [ObjectIdentifier: Parsed] = [:]
    private var held: [Key: (texture: UInt32, turn: Int)] = [:]

    func bind(_ value: Value, for e: Element, size: CGSize, in painter: Painter) -> [BoundInput] {
        guard value != .null, painter.trusted else { return [] }
        let id = ObjectIdentifier(e)
        if parsed[id]?.value != value { parsed[id] = Parsed(value: value, inputs: ShaderInput.list(value), turn: painter.turn) }
        parsed[id]?.turn = painter.turn
        return (parsed[id]?.inputs ?? []).map { BoundInput(texture: texture($0, size, painter), wrap: $0.wrap, linear: $0.linear) }
    }

    private func texture(_ input: ShaderInput, _ size: CGSize, _ painter: Painter) -> UInt32 {
        guard let source = input.source else { return 0 }
        guard case let .asset(name) = source else {
            return keep(.made(source), painter.turn) {
                switch source {
                case let .values(numbers, width, height): return loom_texture_load(UInt32(width), UInt32(height), [], 0, numbers, numbers.count)
                case let .noise(seed, width, height):
                    let numbers = Self.noise(seed, width * height)
                    return loom_texture_load(UInt32(width), UInt32(height), [], 0, numbers, numbers.count)
                case .asset: return 0
                }
            }
        }
        let host = painter.images.host?(name, size)
        if let next = host?.next { painter.pace(next) }
        guard let image = host?.id ?? painter.images.picture(name) else {
            painter.spoil()
            return 0
        }
        painter.recordPicture(image, hosted: host.map { _ in (name, size) })
        let stamp = loom_image_keep(image)
        return keep(.image(image, stamp), painter.turn) {
            let width = Int(loom_image_width(image)), height = Int(loom_image_height(image))
            guard ShaderInput.accepts(width, height) else { return 0 }
            var bgra = [UInt8](repeating: 0, count: width * height * 4)
            return loom_image_copy(image, &bgra, bgra.count) ? loom_texture_load(UInt32(width), UInt32(height), bgra, bgra.count, [], 0) : 0
        }
    }

    private func keep(_ key: Key, _ turn: Int, _ make: () -> UInt32) -> UInt32 {
        if case .image(_, 0) = key, let old = held.removeValue(forKey: key) { loom_texture_close(old.texture) }
        let texture = held[key]?.texture ?? make()
        if texture > 0 { held[key] = (texture, turn) }
        return texture
    }

    private static func noise(_ seed: UInt32, _ count: Int) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return Float(state >> 24) / 255
        }
    }

    func finish(turn: Int) {
        parsed = parsed.filter { $0.value.turn >= turn }
        for (key, entry) in held where entry.turn < turn {
            loom_texture_close(entry.texture)
            held[key] = nil
        }
    }

    deinit { held.values.forEach { loom_texture_close($0.texture) } }
}
