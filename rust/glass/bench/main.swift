import Foundation
import LoomCore

struct SceneFrame {
    let plan: MetalGlassPlan
    let opacity: Double?
    let glow: MetalGlassVibrant?

    func build() -> [UInt8] {
        let builder = GlassProgramBuilder(frame: .window(plan.rootPixels))
        let glass = GlassProgramGlass(plan: plan, opacity: opacity)
        precondition(builder.glass(glass, beforeRim: { builder in
            guard let glow else { return true }
            return builder.vibrant(glow, canvas: CGSize(width: plan.root.canvas[0], height: plan.root.canvas[1]),
                scale: plan.root.scale, gamma: plan.root.renderOptions.targetGamma)
        }))
        return builder.finish()!.encoded()!
    }
}

func frames(_ scenario: String) -> [SceneFrame] {
    precondition(scenario == "panel" || scenario == "motion")
    let moving = scenario == "motion"
    return (0..<(moving ? 64 : 1)).map { index in
        let progress = Double(index) / 63
        let eased = progress * progress * (3 - 2 * progress)
        let x = 40 + eased * 152
        let y = 80 - eased * 4
        let width = 155 + eased * 9
        let height = 56 + eased * 3
        let tint = moving ? nil : MetalGlassTintRule.tint(color: [0.62, 0.8, 1, 0.22], dark: false, clear: false, keyWindow: true)
        var scene = MetalGlassControlScenes.scene("regular_light_key")!
        scene.canvas = [420, 240]
        scene.elements = [MetalGlassElement(frame: [x, y, width, height], cornerRadius: height / 2)]
        scene.tint = tint
        scene.renderOptions.targetGamma = 2.2
        scene.foreground = .contentLensing
        let plan = MetalGlassPlan(scene: scene, pad: 8)!
        let glow = moving ? MetalGlassVibrant(matrix: MetalGlassVibrant.offset(0.22), opacity: 0.35 + 0.12 * eased,
            shape: (CGRect(x: x + width * 0.28, y: y + 8, width: 34, height: 30), 12), glow: true) : nil
        return SceneFrame(plan: plan, opacity: moving ? 0.68 + 0.24 * eased : nil, glow: glow)
    }
}

func packet(_ programs: [[UInt8]]) -> Data {
    var data = Data()
    for program in programs {
        let count = UInt32(program.count)
        data.append(contentsOf: [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: count >> $0) })
        data.append(contentsOf: program)
    }
    return data
}

struct FixtureWriter {
    var parts: [String] = []

    mutating func put<T>(_ value: T) { parts.append(String(describing: value)) }
    mutating func ints<T: BinaryInteger>(_ values: [T]) { values.forEach { put($0) } }
    mutating func doubles(_ values: [Double]) { ints(values.map(\.bitPattern)) }
    mutating func floats(_ values: [Float]) {
        put(values.count)
        ints(values.map(\.bitPattern))
    }
    mutating func optional(_ values: [Float]?) {
        put(values == nil ? 0 : 1)
        if let values { floats(values) }
    }

    mutating func append(_ frame: SceneFrame) {
        let plan = frame.plan
        let scene = plan.root
        let pyramid = plan.pyramid
        let gamma = scene.renderOptions.targetGamma
        ints(plan.rootPixels)
        ints(plan.originPixels)
        ints([plan.width, plan.height])
        doubles(Array(plan.canvas.prefix(2)))
        ints(pyramid.capSize)
        ints(pyramid.capOriginCanvas)
        doubles([pyramid.cpx])
        ints([pyramid.captureHalf, pyramid.downsampleCapture, pyramid.yUp].map { $0 ? 1 : 0 })
        ints(pyramid.texCoordBase)
        put(plan.scene.renderOptions.pyramidEdgeMode)
        put(pyramid.skipsPyramid ? 0 : 1)
        if !pyramid.skipsPyramid {
            ints(pyramid.storedSize)
            put(pyramid.mips)
            put(pyramid.noBaseMip ? 0 : 1)
            if !pyramid.noBaseMip {
                let size = pyramid.levelSize(0)
                ints([size.width, size.height])
            }
            put(pyramid.blurredLevel < pyramid.mips ? 1 : 0)
            if pyramid.blurredLevel < pyramid.mips {
                ints([pyramid.blurredLevel, pyramid.blurredSize.width, pyramid.blurredSize.height])
            }
            let down = Array(pyramid.downsampledLevels)
            put(down.count)
            for level in down {
                let size = pyramid.levelSize(level)
                ints([level, size.width, size.height])
            }
        }
        floats(MetalGlassPacker.pack(scene: scene, capture: pyramid.geometry))
        optional(scene.tint.map { MetalGlassTintPacker.pack($0, gamma: gamma, offscreen8: true) })
        optional(scene.foreground.map {
            MetalGlassForegroundPacker.pack($0, scale: scene.scale, width: plan.rootPixels[0], height: plan.rootPixels[1], aspect: nil)
        })
        optional(scene.rimValues())
        optional(frame.opacity.flatMap { scene.rimValues(opacity: $0) })
        put(frame.opacity == nil ? 0 : 1)
        if let opacity = frame.opacity { doubles([opacity]) }
        put(frame.glow == nil ? 0 : 1)
        if let glow = frame.glow, let shape = glow.shape?.0 {
            floats(glow.parameters(canvas: CGSize(width: scene.canvas[0], height: scene.canvas[1]), scale: scene.scale, gamma: gamma))
            doubles([shape.origin.x, shape.origin.y, shape.size.width, shape.size.height, scene.scale])
        }
    }
}

func consume(_ bytes: [UInt8], _ signature: inout UInt64) {
    signature = (signature &* 16777619) ^ UInt64(bytes.count)
    signature ^= UInt64(bytes[bytes.count / 2])
}

let arguments = CommandLine.arguments
let sceneFrames = frames(arguments[2])
if arguments[1] == "export" {
    var fixture = FixtureWriter()
    fixture.put(MetalGlassGlowTables.noiseSide)
    fixture.put(MetalGlassGlowTables.noise.count)
    fixture.ints(MetalGlassGlowTables.noise)
    fixture.put(sceneFrames.count)
    for frame in sceneFrames { fixture.append(frame) }
    try fixture.parts.joined(separator: " ").write(toFile: arguments[3], atomically: true, encoding: .utf8)
    try packet(sceneFrames.map { $0.build() }).write(to: URL(fileURLWithPath: arguments[4]))
} else {
    precondition(arguments[1] == "measure")
    let warmups = Int(arguments[3])!, count = Int(arguments[4])!
    var signature: UInt64 = 0
    for index in 0..<warmups {
        consume(sceneFrames[index % sceneFrames.count].build(), &signature)
    }
    var samples = [UInt64](repeating: 0, count: count)
    for index in 0..<count {
        let frame = sceneFrames[index % sceneFrames.count]
        let start = DispatchTime.now().uptimeNanoseconds
        let bytes = frame.build()
        samples[index] = DispatchTime.now().uptimeNanoseconds - start
        consume(bytes, &signature)
    }
    let status = try String(contentsOfFile: "/proc/self/status", encoding: .utf8)
    let peak = status.split(separator: "\n").first { $0.hasPrefix("VmHWM:") }!
        .split(whereSeparator: \.isWhitespace)[1]
    print(signature)
    print(peak)
    for sample in samples { print(sample) }
}
