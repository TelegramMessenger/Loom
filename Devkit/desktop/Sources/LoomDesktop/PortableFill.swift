import Foundation
import LoomCore

final class PortableFills {
    static let movingSide = 1024.0
    static let stillSide = 1024.0
    private static let placedMovingSide = 128.0
    private static let placedStillSide = 384.0
    private static let movingWork = 2e6
    private static let stillWork = 2e7
    private static let leastWork = movingWork / 32

    private struct Key: Equatable {
        let width: Int
        let height: Int
        let size: CGSize
        let arguments: [SIMD4<Float>]
        let time: Float
        var place = ""
        var count = 0
        var records: UInt32?
        var shader = ""
        var image: InstanceImage?
    }

    private final class Shown {
        var key: Key?
        var bgra: [UInt8] = []
        var rows = 1
        var turn = 0
    }

    private let programs: [String: LoomShaderProgram]
    private var machines: [String: LoomShaderMachine] = [:]
    private var works: [String: Double] = [:]
    private var shown: [ObjectIdentifier: Shown] = [:]
    private var spent = 0.0
    private var recorded = 0.0
    private(set) var computed = 0
    let shaders: DocumentShaders
    private static let recordSide = 128.0
    private static let movingRecordWork = 1e6
    private static let stillRecordWork = 4e6
    private static let recordWork = 8.0
    private static let pixelWork = 12.0
    private static let texturePixels = 4 * 1_048_576
    private var remainingPixels = texturePixels
    private var textures: [InstanceImage: (pixels: InstancePixels, turn: Int)] = [:]

    init(_ document: Document) {
        shaders = DocumentShaders(document)
        var programs: [String: LoomShaderProgram] = [:]
        for info in LoomShaderCode.shaders(in: document.meta) {
            if let program = LoomShaderCode.program(info), [.fill, .instance, .place].contains(program.kind) { programs[info.name] = program }
        }
        self.programs = programs
    }

    func draws(_ name: String) -> Bool { programs[name]?.kind == .fill }

    func instances(_ name: String) -> Bool { programs[name]?.kind == .instance }

    func places(_ name: String, with place: String) -> Bool { programs[name]?.kind == .instance && programs[place]?.kind == .place }

    private func machine(_ name: String) -> LoomShaderMachine? {
        if let known = machines[name] { return known }
        guard let program = programs[name], let made = try? LoomShaderMachine(program) else { return nil }
        machines[name] = made
        return made
    }

    func picture(_ name: String, for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (bgra: [UInt8], width: Int)? {
        guard let shader = shaders[name], shader.kind == .fill, size.width > 0, size.height > 0 else { return nil }
        let wanted = max(Double(size.width), Double(size.height)) * magnitude, area = Double(size.width) * Double(size.height) * magnitude * magnitude
        let work = moving ? max(Self.movingWork - spent, Self.leastWork) : Self.stillWork
        let fit = min(1, (moving ? Self.movingSide : Self.stillSide) / max(1, wanted), (work / max(1, shader.cost * area)).squareRoot())
        let width = max(1, Int((Double(size.width) * magnitude * fit).rounded())), height = max(1, Int((Double(size.height) * magnitude * fit).rounded()))
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time)
        if held.key == key { return (held.bgra, width) }
        guard let bgra = shader.picture(width: width, height: height, size: size, arguments: arguments, time: time) else { return nil }
        if moving { spent += shader.cost * Double(width * height) }
        held.key = key
        held.bgra = bgra
        computed += 1
        return (bgra, width)
    }

    func placed(_ name: String, place: String, count: Int, for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (bgra: [UInt8], width: Int)? {
        guard let fragment = machine(name), let placer = machine(place), size.width > 0, size.height > 0 else { return nil }
        let wanted = max(Double(size.width), Double(size.height)) * magnitude
        let fit = min(1, (moving ? Self.placedMovingSide : Self.placedStillSide) / max(1, wanted))
        let width = max(1, Int((Double(size.width) * magnitude * fit).rounded())), height = max(1, Int((Double(size.height) * magnitude * fit).rounded()))
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time, place: place, count: count)
        if held.key == key { return (held.bgra, width) }
        var color = [SIMD4<Float>](repeating: .zero, count: width * height)
        LoomPlacedSprites.draw(fragment: fragment, placer: placer, count: count, size: SIMD2(Float(size.width), Float(size.height)), width: width, height: height,
                               time: time, arguments: arguments.values, into: &color)
        let bgra = InstanceRaster.bgra(color)
        held.key = key
        held.bgra = bgra
        computed += 1
        return (bgra, width)
    }

    private func pixels(_ image: InstanceImage, turn: Int) -> (pixels: InstancePixels?, waits: Bool) {
        if let known = textures[image] {
            textures[image]?.turn = turn
            return (known.pixels, false)
        }
        guard let area = image.area else { return (nil, false) }
        guard area <= remainingPixels else { return (nil, true) }
        remainingPixels -= area
        let made = image.pixels()
        if let made, image.stamp > 0 { textures[image] = (made, turn) }
        return (made, false)
    }

    private func work(_ name: String) -> Double {
        if let known = works[name] { return known }
        let made = programs[name]?.work ?? 1
        works[name] = made
        return made
    }

    func records(_ name: String, targets: [LoomShaderInstanceSpec], positions: [[Float]], asset: InstanceAsset?, image: InstanceImage?,
                 for e: Element, size: CGSize, magnitude: Double, arguments: ShaderArguments, time: Float, moving: Bool, turn: Int) -> (picture: (bgra: [UInt8], width: Int)?, waits: Bool) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              magnitude.isFinite, magnitude > 0, targets.count == positions.count else { return (nil, false) }
        var fit = min(magnitude, Self.recordSide / max(Double(size.width), Double(size.height)))
        func side(_ length: CGFloat) -> Int { max(1, Int((Double(length) * fit).rounded())) }
        var width = side(size.width), height = side(size.height)
        let id = ObjectIdentifier(e), held = shown[id] ?? Shown()
        shown[id] = held
        held.turn = turn
        let key = Key(width: width, height: height, size: size, arguments: arguments.values, time: time, records: e.styleStamp, shader: name, image: image)
        if !moving, held.key == key { return (held.bgra.isEmpty ? nil : (held.bgra, held.bgra.count / 4 / held.rows), false) }
        held.key = nil
        let fragment = instances(name) ? machine(name) : nil
        guard fragment != nil || name == "atlas" else { return (nil, false) }
        var texture: InstanceTexture?
        if let asset, let image {
            let found = pixels(image, turn: turn)
            if found.waits { return (nil, true) }
            texture = found.pixels.flatMap { InstanceTexture($0, columns: asset.columns, rows: asset.rows, linear: asset.linear) }
        }
        guard fragment != nil || texture != nil else { return (nil, false) }
        let keeps = !moving && (asset == nil || texture != nil && image?.stamp != 0)
        let limit = keeps ? Self.stillRecordWork : max(Self.movingRecordWork - recorded, Self.movingRecordWork / 16)
        let weight = Self.pixelWork + (fragment == nil ? 0 : work(name))
        let quads = targets.enumerated().compactMap { InstanceQuad($1, values: positions[$0], index: $0, grid: texture?.grid) }
        func cost() -> Double {
            Double(width * height) + Double(quads.count) * Self.recordWork + Double(InstanceRaster.pixels(quads, width: width, height: height, size: size)) * weight
        }
        var spending = cost()
        while spending > limit, width > 1 || height > 1 {
            fit *= min(0.7, (limit / spending).squareRoot())
            (width, height) = (side(size.width), side(size.height))
            spending = cost()
        }
        var bgra: [UInt8] = []
        if spending <= limit {
            let raster = InstanceRaster(width: width, height: height, size: size, fragment: fragment, texture: texture, arguments: arguments.values, time: time)
            quads.forEach(raster.draw)
            bgra = InstanceRaster.bgra(raster.color)
            computed += 1
            if !keeps { recorded += spending }
        }
        if keeps {
            held.key = key
            held.bgra = bgra
            held.rows = height
        }
        return (bgra.isEmpty ? nil : (bgra, width), false)
    }

    func finish(turn: Int) {
        spent = 0
        recorded = 0
        remainingPixels = Self.texturePixels
        textures = textures.filter { $0.value.turn >= turn }
        shown = shown.filter { $0.value.turn >= turn }
    }
}
