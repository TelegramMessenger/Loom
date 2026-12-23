import Foundation

public enum GlassProgramWarmup {
    public static let side = 64

    public static func program() -> GlassProgram {
        let textures = [GlassProgramFormat.rgba16Float, .rgba8Unorm, .rgba16Float, .r32Float].map { GlassProgramTexture(width: 8, height: 8, format: $0) }
        let input = GlassProgramBinding.texture(0)
        func zeros(_ count: Int) -> GlassProgramBinding { .uniform([Float](repeating: 0, count: count)) }
        let glass: [GlassProgramBinding] = [input, .linearSampler, zeros(332), zeros(52), input, zeros(4)]
        let controls = glass + [zeros(84), input, input]
        var steps: [GlassProgramStep] = []

        func draw(_ shader: GlassProgramShader, _ entry: GlassProgramEntry, _ bindings: [GlassProgramBinding], frame: GlassProgramBlend? = nil, offscreen: Bool = false) {
            if let frame {
                steps.append(GlassProgramStep(shader: shader, entry: entry, target: .frame,
                                              action: .draw(blend: frame, first: 0, count: 3, area: [0, 0, Float(side), Float(side)]), bindings: bindings))
            }
            if offscreen {
                steps.append(GlassProgramStep(shader: shader, entry: entry, target: .texture(1, mip: 0),
                                              action: .draw(blend: .replace, first: 0, count: 3, area: nil), bindings: bindings))
            }
        }
        func compute(_ shader: GlassProgramShader, _ entry: GlassProgramEntry, into target: Int, _ bindings: [GlassProgramBinding]) {
            steps.append(GlassProgramStep(shader: shader, entry: entry, target: .texture(target, mip: 0), action: .compute(x: 1, y: 1), bindings: bindings))
        }

        let pyramid: [GlassProgramBinding] = [input, .target, zeros(16), .linearSampler]
        compute(.pyramid16, .capture, into: 2, pyramid)
        for entry in [GlassProgramEntry.capture, .copyBase, .copyBlur, .downsample] {
            compute(.pyramid8, entry, into: 1, pyramid)
        }
        compute(.sdf, .pathCS, into: 3, [.storage([Float](repeating: 0, count: (MetalGlassPathSDF.segmentLimit + 1) * 4)), .target])
        compute(.sdf, .blurCS, into: 3, [zeros(16), .target, input])
        compute(.sdf, .gradientsCS, into: 2, [zeros(16), .target, input, input])
        compute(.sdf, .roundedCS, into: 2, [zeros(16), .target])
        compute(.sdf, .clearCS, into: 2, [zeros(16), .target])
        compute(.sdf, .unionCS, into: 2, [zeros(16), .target, input, input])
        compute(.sdf, .borderCS, into: 2, [zeros(16), .target, input])
        compute(.flood, .floodInitCS, into: 1, [zeros(4), .target, input])
        compute(.flood, .floodJumpCS, into: 1, [zeros(4), .target, input, input])
        compute(.flood, .floodFieldCS, into: 3, [zeros(4), .target, input, input])

        draw(.body, .glassFrag, glass, frame: .sourceOver, offscreen: true)
        draw(.overlay, .tintFrag, glass, frame: .replace)
        draw(.overlay, .rimFrag, glass, frame: .replace)
        draw(.controls, .vibrantFrag, controls, frame: .replace, offscreen: true)
        draw(.controls, .groupFrag, controls, frame: .replace)
        draw(.controls, .overFrag, controls, frame: .sourceOver)
        draw(.controls, .clipFrag, controls, offscreen: true)
        draw(.controls, .displaceFrag, controls, frame: .replace)
        draw(.controls, .foregroundFrag, controls, frame: .sourceOver, offscreen: true)
        draw(.opacity, .keepFrag, [input, input, zeros(4)], offscreen: true)
        draw(.opacity, .mixFrag, [input, input, zeros(4)], frame: .replace)

        return GlassProgram(bounds: [0, 0, Float(side), Float(side)], textures: textures, images: [], steps: steps)
    }
}
