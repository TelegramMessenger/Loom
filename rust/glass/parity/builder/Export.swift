@testable import LoomCore
import Foundation

var fields: [String] = []
var actual = Data()
func put<T>(_ value: T) { fields.append(String(describing: value)) }
func ints<T: BinaryInteger>(_ values: [T]) { values.forEach { put($0) } }
func doubles(_ values: [Double]) { ints(values.map(\.bitPattern)) }
func floats(_ values: [Float]) {
    put(values.count)
    ints(values.map(\.bitPattern))
}
func optional(_ values: [Float]?) {
    put(values == nil ? 0 : 1)
    if let values { floats(values) }
}
func bytes(_ values: [UInt8]) {
    put(values.count)
    ints(values)
}
func write(_ bytes: [UInt8]?) {
    let length = bytes.map { UInt32($0.count) } ?? UInt32.max
    for shift in stride(from: 0, to: 32, by: 8) {
        actual.append(UInt8(truncatingIfNeeded: length >> shift))
    }
    if let bytes { actual.append(contentsOf: bytes) }
}
func frame(_ frame: GlassProgramFrame) {
    ints(frame.originPixels)
    ints(frame.size)
}
func rect(_ value: CGRect?) {
    put(value == nil ? 0 : 1)
    if let value { doubles([value.origin.x, value.origin.y, value.size.width, value.size.height]) }
}
func fieldImage(_ image: MetalGlassFieldPasses.Image) -> Int {
    switch image {
    case .distance: 0
    case .seeds: 1
    case .spareSeeds: 2
    case .across: 3
    case .blurred: 4
    }
}
func path(_ outline: GlassProgramOutline, size: (width: Int, height: Int)) {
    let plan = MetalGlassFieldPasses(steps: outline.localSteps, width: size.width, height: size.height)
    put(plan.images.count)
    ints(plan.images.map(fieldImage))
    put(plan.passes.count)
    for pass in plan.passes {
        switch pass {
        case let .exact(segments): put(0); floats(segments)
        case let .edges(into): put(1); put(fieldImage(into))
        case let .jump(jump, from, into): put(2); ints([jump, fieldImage(from), fieldImage(into)])
        case let .nearest(from): put(3); put(fieldImage(from))
        case let .blur(params, from, into): put(4); floats(params); ints([fieldImage(from), fieldImage(into)])
        case .gradients: put(5)
        }
    }
    let coverage = outline.coverage?(size.width, size.height)
    put(coverage == nil ? 0 : 1)
    if let coverage { bytes(coverage) }
}
func emit(_ glass: GlassProgramGlass, frame screen: GlassProgramFrame) {
    let builder = GlassProgramBuilder(frame: screen)
    _ = builder.glass(glass)
    write(builder.finish()?.encoded())
    put("glass")
    frame(screen)
    frame(.crop(glass.plan))
    ints(glass.plan.rootPixels)
    doubles(Array(glass.plan.canvas.prefix(2)))
    let root = glass.plan.root
    let p = glass.plan.pyramid
    put(root.renderOptions.drawGlass ? 1 : 0)
    put(root.elements.isEmpty ? 0 : 1)
    put(glass.content == nil ? 0 : 1)
    ints(p.capSize)
    ints(p.capOriginCanvas)
    doubles([p.cpx])
    ints([p.captureHalf, p.downsampleCapture, p.yUp].map { $0 ? 1 : 0 })
    ints(p.texCoordBase)
    put(glass.plan.scene.renderOptions.pyramidEdgeMode)
    put(p.skipsPyramid ? 0 : 1)
    if !p.skipsPyramid {
        ints(p.storedSize)
        put(p.mips)
        put(p.noBaseMip ? 0 : 1)
        if !p.noBaseMip {
            let size = p.levelSize(0)
            ints([size.width, size.height])
        }
        put(p.blurredLevel < p.mips ? 1 : 0)
        if p.blurredLevel < p.mips { ints([p.blurredLevel, p.blurredSize.width, p.blurredSize.height]) }
        let down = Array(p.downsampledLevels)
        put(down.count)
        for level in down {
            let size = p.levelSize(level)
            ints([level, size.width, size.height])
        }
    }
    floats(MetalGlassPacker.pack(scene: root, capture: p.geometry))
    let gamma = root.renderOptions.targetGamma
    optional(root.tint.map { MetalGlassTintPacker.pack($0, gamma: gamma, offscreen8: true) })
    optional(root.contentFill.map { MetalGlassTintPacker.pack($0, gamma: gamma) })
    put(root.foreground == nil ? 0 : glass.content == nil ? 1 : 2)
    if let foreground = root.foreground {
        if let content = glass.content {
            ints([content.width, content.height])
            bytes(content.rgba)
            let r = glass.plan.rootRect(content.rect)
            floats(MetalGlassForegroundPacker.pack(foreground, scale: root.scale, width: content.width, height: content.height,
                content: CGRect(x: r[0], y: r[1], width: r[2], height: r[3])))
        } else {
            floats(MetalGlassForegroundPacker.pack(foreground, scale: root.scale, width: glass.plan.rootPixels[0],
                height: glass.plan.rootPixels[1], aspect: glass.foregroundAspect))
        }
    }
    optional(root.rimValues())
    optional(glass.opacity.flatMap { root.rimValues(opacity: $0) })
    put(glass.opacity == nil ? 0 : 1)
    if let opacity = glass.opacity { doubles([opacity]) }
    put(glass.parts.rawValue)
    switch glass.shape {
    case .analytic: put(0)
    case let .path(outline, dark):
        put(1)
        doubles(outline.rect)
        doubles([glass.plan.scene.scale])
        let distances = MetalGlassPathSDF.distances(side: min(outline.box[2], outline.box[3]), dark: dark)
        doubles([distances.zero, distances.one])
        path(outline, size: MetalGlassPathSDF.pixelSize(width: outline.rect[2], height: outline.rect[3], scale: glass.plan.scene.scale)!)
    case let .group(members, bounds, smoothness, clamp):
        put(2)
        let scale = glass.plan.scene.scale
        let local = members.map { member in
            (rect: CGRect(x: member.rect[0], y: member.rect[1], width: member.rect[2], height: member.rect[3]),
             shape: CGSize(width: member.box[2], height: member.box[3]))
        }
        let union = MetalGlassFieldUnion(local, rect: CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3]),
            smoothness: smoothness, clamp: clamp, scale: scale)!
        doubles(bounds)
        ints([union.width, union.height])
        doubles([scale, union.distances.zero, union.distances.one])
        put(union.parts.count)
        for (index, part) in union.parts.enumerated() {
            ints([part.width, part.height])
            floats(part.parameters)
            switch members[index] {
            case let .path(outline):
                put(1)
                path(outline, size: (part.width, part.height))
            case let .rounded(element, _):
                put(0)
                floats(MetalGlassPathSDF.roundedParameters(element, in: local[index].rect, pixel: Float(1 / scale)))
            }
        }
    }
}
func vibrant(_ v: MetalGlassVibrant, mask: GlassProgramMask?, screen: GlassProgramFrame, scale: Double) {
    let canvas = CGSize(width: 320, height: 220)
    let builder = GlassProgramBuilder(frame: screen)
    _ = builder.vibrant(v, mask: mask, canvas: canvas, scale: scale, gamma: 2.2)
    write(builder.finish()?.encoded())
    put("vibrant")
    frame(screen)
    floats(v.parameters(canvas: canvas, scale: scale, gamma: 2.2))
    rect(v.shape?.0)
    rect(v.clip?.0)
    put(v.mask == nil ? 0 : 1)
    put(mask == nil ? 0 : 1)
    if let mask {
        ints([mask.width, mask.height])
        rect(mask.rect)
        bytes(mask.coverage)
    }
    put(v.shadowTable == nil ? 0 : 1)
    if let index = v.shadowTable {
        let table = MetalGlassGlowTables.shadows[index]
        put(table.side)
        floats([Float(table.left), Float(table.top)])
        bytes(Array(MetalGlassGlowTables.shadowTexels[table.offset..<table.offset + table.side * table.side]))
    }
    doubles([scale])
    ints([v.glow, v.direct].map { $0 ? 1 : 0 })
}
var seed: UInt64 = 0x172a_37bc_1234_ff01
func random(_ bound: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1
    return Int((seed >> 32) % UInt64(bound))
}
func makePlan(_ index: Int) -> MetalGlassPlan {
    let x = Double(30 + random(100))
    let y = Double(18 + random(80))
    let width = Double(20 + random(100))
    let height = Double(20 + random(50))
    let dark = index % 2 == 0
    let tint = index % 3 == 0 ? MetalGlassTintRule.tint(color: [0.8, 0.2, 0.4, 0.5], dark: dark, clear: false, keyWindow: true) : nil
    var scene = MetalGlassRecipe(dark: dark, style: .regular, keyWindow: true, interacting: false, tint: tint, smoothness: 8)
        .scene(canvas: [320, 220], scale: [1, 1.25, 2][index % 3], elements: [([x, y, width, height], height / 2)], layerScale: 1)
    scene.renderOptions.targetGamma = 2.2
    if index % 4 == 0 { scene.foreground = .contentLensing }
    return MetalGlassPlan(scene: scene, pad: 8)!
}
bytes(MetalGlassGlowTables.noise)
put(MetalGlassGlowTables.noiseSide)
for index in 0..<80 {
    let plan = makePlan(index)
    let screen: GlassProgramFrame = switch index % 4 {
    case 0: .crop(plan)
    case 1: .window(plan.rootPixels)
    case 2: GlassProgramFrame(originPixels: [plan.originPixels[0] + 7, plan.originPixels[1] + 3], size: [89, 77])
    default: GlassProgramFrame(originPixels: [2_000, 2_000], size: [1, 1])
    }
    let opacity: Double? = [nil, 0, 0.42, 1, .nan][index % 5]
    let content = index % 8 == 0 ? GlassProgramContent(rgba: [UInt8](repeating: 128, count: 24), width: 3, height: 2, rect: [4, 6, 18, 16]) : nil
    emit(GlassProgramGlass(plan: plan, content: content, foregroundAspect: 1.6, opacity: opacity,
        parts: [.whole, .whole, .body, .fringe, .rim][index % 5]), frame: screen)
}
let plan = makePlan(5)
let box = [10.5, 12.5, 50.0, 45.0]
let outline = GlassProgramOutline(steps: [.move([11, 14]), .cubic([50, 10], [55, 29], [45, 49]), .line([10, 41]), .close],
    box: box, rect: box)
emit(GlassProgramGlass(plan: plan, shape: .path(outline, dark: false)), frame: .window(plan.rootPixels))
let large = [10.0, 10.0, 200.0, 190.0]
let long = (0..<500).map { index -> MetalGlassPathSDF.Step in
    let angle = Double(index) / 500 * 2 * .pi
    return .line([110 + cos(angle) * 86, 104 + sin(angle) * 86])
}
let flood = GlassProgramOutline(steps: [.move([196, 104])] + long + [.close], box: large, rect: large) { width, height in
    (0..<(width * height)).map { index in
        let x = Double(index % width) / Double(width) - 0.5
        let y = Double(index / width) / Double(height) - 0.5
        return x * x + y * y < 0.19 ? 255 : 0
    }
}
emit(GlassProgramGlass(plan: plan, shape: .path(flood, dark: true)), frame: .window(plan.rootPixels))
var missing = flood
missing.coverage = nil
emit(GlassProgramGlass(plan: plan, shape: .path(missing, dark: true)), frame: .crop(plan))
let member = GlassProgramMember.rounded(plan.scene.elements[0], rect: [48, 20, 20, 30])
emit(GlassProgramGlass(plan: plan, shape: .group([.path(outline), member], rect: [8, 9, 63, 51], smoothness: 6, clamp: 20)),
    frame: .window(plan.rootPixels))
for index in 0..<48 {
    let size = (3 + random(10), 4 + random(8))
    let area = CGRect(x: index % 3 == 0 ? -3.5 : 7.125, y: Double(random(20)) + 0.125, width: 19.25, height: 8.875)
    let mask = index % 3 == 0 ? nil : GlassProgramMask(coverage: (0..<(size.0 * size.1)).map { _ in UInt8(random(256)) },
        width: size.0, height: size.1, rect: area)
    let shape = index % 6 == 0 ? nil : (area.insetBy(dx: -5, dy: -5), 4.0)
    let clip = index % 5 == 0 ? (CGRect(x: 60.5, y: 60.25, width: 8, height: 8), 1.0) : nil
    let v = MetalGlassVibrant(matrix: MetalGlassVibrant.offset(0.2), opacity: 0.63, shape: shape, clip: clip, glow: index % 2 == 0, direct: index % 4 == 0)
    vibrant(v, mask: mask, screen: GlassProgramFrame(originPixels: [3, 2], size: [108, 92]), scale: [1, 1.25, 2][index % 3])
}
for index in 0..<128 {
    let screen = GlassProgramFrame(originPixels: [random(100) - 50, random(100) - 50], size: [320, 220])
    let values = [random(420) - 80, random(320) - 80, random(90) - 10, random(80) - 10].map { Double($0) / 2 }
    let scale = [0.125, 1, 1.5, 2][index % 4]
    let rectangle = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    let even = index % 3 != 0
    let outset = index % 4
    put("box")
    frame(screen)
    doubles(values)
    doubles([scale])
    ints([outset, even ? 1 : 0])
    let area = GlassProgramBuilder(frame: screen).box(rectangle, scale: scale, outset: outset, even: even)?.area
    write(area.map(floatBytes))
}
func floatBytes(_ values: [Float]) -> [UInt8] {
    values.flatMap { word in
        let bits = word.bitPattern
        return [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: bits >> $0) }
    }
}
for _ in 0..<512 {
    put("padded")
    let values = (0..<20).map { _ in Float(bitPattern: UInt32(random(Int(UInt32.max)))) } + [0, -0.0, .infinity, -.infinity, .nan]
    floats(values)
    write(floatBytes(GlassProgramBuilder.padded(values, 27)))
}
try fields.joined(separator: " ").write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
try actual.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
