import Foundation
@testable import LoomCore

var output = Data()
func line(_ value: String) { output.append(contentsOf: (value + "\n").utf8) }
func flag(_ value: Bool) -> Int { value ? 1 : 0 }

for entry in GlassProgramEntry.allCases { line("\(entry.rawValue) \(entry.name)") }
var seed: UInt32 = 7
func next() -> UInt32 {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    return seed
}

for index in 0..<512 {
    let variant = index % 32
    let values = [Float(bitPattern: next()), Float(bitPattern: next()), Float(bitPattern: next()),
                  Float(bitPattern: 0x8000_0000), Float(bitPattern: 0x7fc0_1234)]
    let pixels = (0..<3).map { _ in UInt8(truncatingIfNeeded: next()) }
    let id = UInt64(next()) | (UInt64(next()) << 32)
    let formats: [GlassProgramFormat] = [.rgba8Unorm, .rgba16Float, .r32Float, .r8Unorm]
    let textures = formats.map { format in
        GlassProgramTexture(width: variant == 1 ? 16_385 : variant == 20 ? 16_384 : 32,
                            height: variant == 2 ? 0 : variant == 20 ? 1 : 16,
                            format: format, mips: variant == 3 ? 16 : variant == 4 ? 7 : variant == 20 ? 15 : 6)
    }
    let pixelTexture = GlassProgramTexture(width: 3, height: 1, format: .r8Unorm, mips: 1)
    let inner = GlassProgramStep(shader: .sdf, entry: .pathCS, target: variant == 16 ? .frame : .image,
                                 action: .compute(x: 3, y: 1), bindings: [variant == 15 ? .frame : .image(variant == 14 ? 1 : 0)])
    let images = [
        GlassProgramImage(id: id, texture: pixelTexture, content: .pixels(variant == 17 ? [pixels[0]] : pixels)),
        GlassProgramImage(id: ~id, texture: pixelTexture, content: .steps(textures: [], steps: [inner]))
    ]
    var bindings: [GlassProgramBinding] = [.frame, .texture(0), .textureMip(1, mip: 5), .image(1),
                                           .linearSampler, .uniform(values), .storage(values), .target]
    switch variant {
    case 5: bindings[1] = .texture(-1)
    case 6: bindings[2] = .textureMip(1, mip: 6)
    case 7: bindings[3] = .image(2)
    case 8: bindings[5] = .uniform([])
    case 21: bindings[1] = .texture(Int.max)
    default: break
    }
    let area: [Float]?
    switch variant {
    case 11, 26: area = nil
    case 12: area = [.infinity, 0, 1, 1]
    case 13: area = [-1, 0, 1, 1]
    case 20: area = [0, -0.0, 16_384, 16_384]
    default: area = [0, -0.0, 1, 2]
    }
    let action: GlassProgramAction
    if [9, 10, 20, 24, 25].contains(variant) {
        action = .compute(x: variant == 10 ? 0 : variant == 20 ? 16_384 : variant == 25 ? 16_385 : 16, y: 1)
    } else {
        action = .draw(blend: index % 2 == 0 ? .replace : .sourceOver, first: variant == 18 ? 1025 : 1024,
                       count: variant == 19 ? 0 : 1024, area: area)
    }
    let target: GlassProgramTarget
    switch variant {
    case 9, 10, 20, 24, 25, 26: target = .texture(variant == 24 ? 3 : 1, mip: 0)
    case 22: target = .image
    case 23: target = .texture(0, mip: -1)
    default: target = .frame
    }
    let shaders = GlassProgramShader.allCases, entries = GlassProgramEntry.allCases
    let step = GlassProgramStep(shader: shaders[index % shaders.count], entry: entries[index % entries.count],
                                target: target, action: action, bindings: bindings)
    let bounds: [Float]
    switch variant {
    case 27: bounds = [.nan, 0, 0, 0]
    case 28: bounds = [1_000_000.0625, 0, 0, 0]
    case 29: bounds = [-.infinity, 0, 0, 0]
    default: bounds = [-1_000_000, -0.0, Float(index) / 16, 1_000_000]
    }
    let program = GlassProgram(bounds: bounds, textures: textures, images: images, steps: [step])
    let encoded = program.encoded() ?? []
    var writer = GlassProgramWriter()
    writer.step(step, imageName: { id ^ UInt64(truncatingIfNeeded: $0) })
    line("\(flag(program.isValid)) \(program.byteCount) \(encoded.count) \(writer.bytes.count)")
    output.append(contentsOf: encoded)
    output.append(contentsOf: writer.bytes)
}

let texture = GlassProgramTexture(width: 1, height: 1, format: .r32Float, mips: 1)
let empty = GlassProgram(bounds: [0, 0, 0, 0], textures: [texture], images: [], steps: [])
let values = [Float](repeating: 0, count: 65_536)
let large = [GlassProgramBinding](repeating: .storage(values), count: 16)
let base = GlassProgramStep(shader: .body, entry: .blurCS, target: .texture(0, mip: 0),
                            action: .compute(x: 1, y: 1), bindings: large)
for count in [64_867, 64_868, 64_869, 65_536, 65_537] {
    var program = empty
    program.steps = [GlassProgramStep](repeating: base, count: 16)
    program.steps[15].bindings[15] = .storage([Float](repeating: 0, count: count))
    line("\(flag(program.isValid)) \(program.byteCount)")
}
for count in [64, 65] {
    var program = empty, images = empty
    program.textures = [GlassProgramTexture](repeating: texture, count: count)
    images.images = [GlassProgramImage](repeating: GlassProgramImage(id: 0, texture: texture, content: .pixels([0, 0, 0, 0])), count: count)
    line("\(flag(program.isValid)) \(program.byteCount) \(flag(images.isValid)) \(images.byteCount)")
}
for count in [256, 257] {
    var step = base, program = empty
    step.bindings = []
    program.steps = [GlassProgramStep](repeating: step, count: count)
    line("\(flag(program.isValid)) \(program.byteCount)")
}
FileHandle.standardOutput.write(output)
