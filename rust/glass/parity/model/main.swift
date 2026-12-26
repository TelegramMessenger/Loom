import Foundation
@testable import LoomCore

func emit<T: BinaryInteger>(_ name: String, _ values: [T]) {
    print(name, values.map(String.init).joined(separator: " "))
}
func floats(_ name: String, _ values: [Float]) {
    emit(name, values.map(\.bitPattern))
}
func doubles(_ name: String, _ values: [Double]) {
    emit(name, values.map(\.bitPattern))
}
func capture(_ name: String, _ value: MetalGlassCapture) {
    doubles(name, value.originPoints + [value.texelsPerPoint])
    emit(name, [value.width, value.height])
}
var rng: UInt32 = 7
func next() -> UInt32 {
    rng = rng &* 1_664_525 &+ 1_013_904_223
    return rng
}
func random() -> Double { Double(next() >> 8) / 16_777_216 }
let half: [Float] = [0, -0.0, 0.1, -0.3, 2049, 2051, 65504, 65519, 65520,
                     1e-8, 3e-8, 1e-5, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .infinity, -.infinity,
                     Float(bitPattern: 0x7fc00020)]
floats("half", half.map(MetalGlassHalf.round))
floats("random-half", (0..<4096).map { _ in MetalGlassHalf.round(Float(bitPattern: next())) })

let widths: [Double] = [0, 0.125, 40, 48, 60, 64, 96, 130, 131, 144.265, 144.282, 152.125, 152.141,
                        153.484, 153.5, 156.734, 156.75, 160, 192, 600, 1600]
for index in 0..<240 {
    let width = index < widths.count ? widths[index] : random() * 1800
    let scale = [1.0, 2, 3, 4][index % 4]
    let dark = index & 1 != 0
    let recipe = MetalGlassRecipe(dark: dark, style: index & 2 != 0 ? .clear : .regular,
        keyWindow: index & 4 == 0, subdued: index & 8 != 0, interacting: index & 16 != 0,
        tint: MetalGlassRecipe.systemBlueTint(dark: dark, alpha: index % 3 == 0 ? 1 : 0.625))
    var frames = [(frame: [100.125, 75.625, width + 13, width], cornerRadius: index % 3 == 0 ? 0.0 : 24)]
    if index % 5 == 0 {
        frames.append(contentsOf: (0..<17).map { k in ([120.0 + Double(k), 80, width + 32, width + 24], 12) })
    }
    let canvas: [Double] = [2048, 1800]
    var scene = recipe.scene(canvas: canvas, scale: scale, elements: frames, layerScale: index % 3 == 0 ? 0.5 : 1)
    let names = MetalGlassNumber.names
    doubles("recipe", names.map { scene.inputs.num($0) })
    doubles("scene", [scene.marginWidth,scene.backdropScale,scene.smoothness] + scene.unionFrame)
    if index % 6 == 0 {
        scene = scene.offset(by: -0.75, 0.25, canvas: canvas)
    }
    scene.originPx = [-13.5, 7.25]
    scene.shapeTransform = [102, 75, 1.75, 0.625]
    scene.elements[0].stretch = CGSize(width: 1.5, height: 0.75)
    scene.elements[0].continuous = index % 3 != 0
    scene.renderOptions.pyramidCoversStretch = index % 2 == 0
    scene.renderOptions.pyramidYUp = index % 3 != 0
    scene.renderOptions.pyramidCaptureFormat = ["auto", "8", "16f"][index % 3]
    scene.renderOptions.pyramidNoBaseMip = index % 3 - 1
    scene.renderOptions.captureSnap = ["down", "none", "nearest", "down8"][index % 4]
    scene.renderOptions.targetGamma = index % 2 == 0 ? 2.2 : 1
    scene.renderOptions.headroom = 0.875 + random() * 3
    if index % 3 == 0 {
        for name in ["BlurRadius", "BleedOpacity", "ShadowOpacity", "ShadowVibrancyContribution", "BlurFillLightenOpacity",
                     "BlurFillDarkenOpacity", "SDRShadowOpacity", "AberrationAmount", "AberrationAngle", "MaxHeadroom",
                     "KeyFillHighlightSpread", "KeyFillHighlightAngle", "FaceColorMatrixWhite", "RefractionOpacity"] {
            scene.inputs[name] = random() * 2 - 0.25
        }
        scene.inputs.numbers["KeyFillHighlightSpreadSDR"] = nil
        scene.inputs.colors["BleedColorMatrixFillColor"] = [0.2, 0.3, 0.4, 0.5]
    }
    if index % 11 == 0 {
        for name in ["BlurRadius", "BleedOpacity", "ShadowOpacity", "BlurFillLightenOpacity",
                     "BlurFillDarkenOpacity", "BlurFillNormalOpacity"] { scene.inputs[name] = 0 }
    }
    let plan = MetalGlassPyramidPlan(scene: scene)
    doubles("pyramid", [plan.c, plan.cpx, plan.radiusL0, plan.apron] + plan.extent)
    emit("pyramid-bounds", plan.windowTexels + plan.capOrigin + plan.capSize + plan.l0Origin + plan.dst0 + plan.texCoordBase +
         plan.capOriginCanvas + plan.l0OriginCanvas + plan.storedSize + plan.pyramidBounds)
    emit("pyramid-choices", [plan.mips, plan.nTop, plan.grid] +
        [plan.downsampleCapture, plan.yUp, plan.noBaseMip, plan.captureHalf, plan.skipsPyramid, plan.captureLossyByRule, plan.pyramidLossyByRule].map { $0 ? 1 : 0 })
    capture("capture", MetalGlassCapture(scene: scene))
    capture("geometry", plan.geometry)
    let sdf = MetalGlassPacker.sdfArgs(scene.elements[0])
    floats("sdf", sdf.arg + sdf.tr + sdf.arg2)
    floats("uniforms", MetalGlassPacker.pack(scene: scene, capture: plan.geometry))
    floats("rim", MetalGlassRimPacker.pack(scene.rim!, effectOffset: -0.25, gamma: scene.renderOptions.targetGamma))
    floats("tint", MetalGlassTintPacker.pack(scene.tint!, gamma: scene.renderOptions.targetGamma, offscreen8: index % 2 == 0))
    if let fill = scene.contentFill { floats("content", MetalGlassTintPacker.pack(fill)) }
    var fg = [MetalGlassForeground(), .contentLensing, .none][index % 3]
    fg.edgeOpacityStart = random() * 2 - 0.5
    fg.edgeOpacityEnd = random() * 2 - 0.5
    floats("foreground", MetalGlassForegroundPacker.pack(fg, scale: scale, width: plan.geometry.width, height: plan.geometry.height))
    emit("offscreen", MetalGlassForeground.contentOffscreen(glassPixels: frames[0].frame))
    let matrix = MetalGlassColorMatrix.yccComposite(white: random(), black: random(), saturation: random() * 2, fill: scene.inputs.color("FaceColorMatrixFillColor"))
    doubles("matrix", matrix.rows.flatMap { $0 })
    print("variant", MetalGlassPacker.flags(scene.inputs).name)
}
