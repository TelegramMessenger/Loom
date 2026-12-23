import Foundation
import LoomCore
import Metal
import LoomSIMD

struct TiltShift3D: Equatable {
    var focus: Float
    var band: Float
    var blur: Float

    static let maxBlur: Float = 24
    static let maxLevels = 6
    static let levelSigma: [Float] = [0, 2.0, 4.47, 9.17, 18.44, 36.93, 73.9]

    init(focus: Float, band: Float, blur: Float) {
        self.focus = focus.clamped(0...1)
        self.band = band.clamped(0...0.5)
        self.blur = blur.clamped(0...Self.maxBlur)
    }

    init?(_ value: Value?) {
        guard let list = value?.asList, list.count == 3 else { return nil }
        self.init(focus: Scene3DModel.float(list[0], 0.5), band: Scene3DModel.float(list[1], 0.1), blur: Scene3DModel.float(list[2], 0))
        guard blur > 0, focus - band > 0 || focus + band < 1 else { return nil }
    }

    func ramp(atY y: Float) -> Float {
        let offset = y - focus
        let distance = offset < 0 ? (-offset - band) / max(focus - band, 1e-4) : (offset - band) / max(1 - focus - band, 1e-4)
        let t = distance.clamped(0...1)
        return t * t * (3 - 2 * t)
    }

    func sigma(atY y: Float, pixelsPerPoint: Float) -> Float {
        blur * pixelsPerPoint * ramp(atY: y)
    }

    static func level(forSigma sigma: Float) -> Float {
        var level: Float = 0
        for k in 0 ..< maxLevels where sigma > levelSigma[k] {
            let lo = levelSigma[k], hi = levelSigma[k + 1]
            level = Float(k) + ((sigma * sigma - lo * lo) / (hi * hi - lo * lo)).clamped(0...1)
        }
        return level
    }

    static func levelCount(sigma: Float, width: Int, height: Int) -> Int {
        guard sigma > 0, width >= 4, height >= 4 else { return 0 }
        var count = 0
        var w = width, h = height
        while count < maxLevels, w >= 4, h >= 4 {
            w = (w + 1) / 2
            h = (h + 1) / 2
            count += 1
            if levelSigma[count] >= sigma { break }
        }
        return count
    }

    func blurredRows(height: Int) -> [Range<Int>] {
        guard height > 0 else { return [] }
        let top = min(height, max(0, Int((Float(height) * (focus - band)).rounded(.up)) + 1))
        let bottom = min(height, max(0, Int((Float(height) * (focus + band)).rounded(.down)) - 1))
        if top >= bottom { return [0 ..< height] }
        return [0 ..< top, bottom ..< height].filter { !$0.isEmpty }
    }
}

struct TiltShiftFrame {
    var effect: TiltShift3D
    var pixelsPerPoint: Float
}

final class TiltShiftPipelines {
    let down: MTLRenderPipelineState
    let up: MTLRenderPipelineState

    private static let lock = NSLock()
    private static var built: [ObjectIdentifier: TiltShiftPipelines] = [:]
    private static var building: Set<ObjectIdentifier> = []
    private static var failed: Set<ObjectIdentifier> = []

    static func unavailable(on device: MTLDevice) -> Bool {
        lock.withLock { failed.contains(ObjectIdentifier(device)) }
    }

    static func shared(_ device: MTLDevice, wait: Bool) -> TiltShiftPipelines? {
        let id = ObjectIdentifier(device)
        let state = lock.withLock { () -> (ready: TiltShiftPipelines?, usable: Bool, starts: Bool) in
            if let ready = built[id] { return (ready, true, false) }
            if failed.contains(id) { return (nil, false, false) }
            if wait || building.contains(id) { return (nil, true, false) }
            building.insert(id)
            return (nil, true, true)
        }
        if let ready = state.ready { return ready }
        guard state.usable else { return nil }
        if wait { return finish(TiltShiftPipelines(device: device), id) }
        if state.starts {
            DispatchQueue.global(qos: .userInitiated).async { _ = finish(TiltShiftPipelines(device: device), id) }
        }
        return nil
    }

    private static func finish(_ made: TiltShiftPipelines?, _ id: ObjectIdentifier) -> TiltShiftPipelines? {
        lock.withLock {
            building.remove(id)
            if let made {
                if built[id] == nil { built[id] = made }
            } else if built[id] == nil {
                failed.insert(id)
            }
            return built[id]
        }
    }

    init?(device: MTLDevice) {
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: TiltShiftPipelines.source, options: nil)
        } catch {
            NSLog("Loom3D: the tilt-shift shaders don't compile, so scenes draw without it: %@", "\(error)")
            return nil
        }
        guard let vertex = library.makeFunction(name: "loom3dTiltShiftVertex"),
              let downFragment = library.makeFunction(name: "loom3dTiltShiftDown"),
              let upFragment = library.makeFunction(name: "loom3dTiltShiftUp") else { return nil }
        let downDescriptor = MTLRenderPipelineDescriptor()
        downDescriptor.vertexFunction = vertex
        downDescriptor.fragmentFunction = downFragment
        downDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let upDescriptor = MTLRenderPipelineDescriptor()
        upDescriptor.vertexFunction = vertex
        upDescriptor.fragmentFunction = upFragment
        let blend = upDescriptor.colorAttachments[0]!
        blend.pixelFormat = .bgra8Unorm
        blend.isBlendingEnabled = true
        blend.sourceRGBBlendFactor = .sourceAlpha
        blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blend.sourceAlphaBlendFactor = .zero
        blend.destinationAlphaBlendFactor = .one
        guard let down = try? device.makeRenderPipelineState(descriptor: downDescriptor),
              let up = try? device.makeRenderPipelineState(descriptor: upDescriptor) else { return nil }
        self.down = down
        self.up = up
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct TiltShiftOut { float4 position [[position]]; float2 uv; };

    constant float loom3dTiltLevelSigma[7] = { 0.0, 2.0, 4.47, 9.17, 18.44, 36.93, 73.9 };

    vertex TiltShiftOut loom3dTiltShiftVertex(uint vid [[vertex_id]]) {
        TiltShiftOut o;
        float2 p = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
        o.position = float4(p, 0.0, 1.0);
        o.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        return o;
    }

    float loom3dTiltLevel(float y, float4 shape) {
        float focus = shape.x, band = shape.y;
        float offset = y - focus;
        float distance = offset < 0.0 ? (-offset - band) / max(focus - band, 1e-4) : (offset - band) / max(1.0 - focus - band, 1e-4);
        float sigma = shape.z * smoothstep(0.0, 1.0, distance);
        float level = 0.0;
        for (int k = 0; k < 6; k++) {
            float lo = loom3dTiltLevelSigma[k], hi = loom3dTiltLevelSigma[k + 1];
            if (sigma > lo) { level = float(k) + saturate((sigma * sigma - lo * lo) / (hi * hi - lo * lo)); }
        }
        return min(level, shape.w);
    }

    fragment float4 loom3dTiltShiftDown(TiltShiftOut in [[stage_in]], texture2d<float> source [[texture(0)]], sampler linear [[sampler(0)]]) {
        float2 texel = 1.0 / float2(source.get_width(), source.get_height());
        const float3 weights = float3(6.0, 20.0, 6.0) / 32.0;
        float4 sum = float4(0.0);
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                float2 offset = float2(float(x - 1), float(y - 1)) * (5.0 / 3.0) * texel;
                sum += source.sample(linear, in.uv + offset) * (weights[x] * weights[y]);
            }
        }
        return sum;
    }

    fragment float4 loom3dTiltShiftUp(TiltShiftOut in [[stage_in]], texture2d<float> coarse [[texture(0)]], sampler linear [[sampler(0)]], constant float4 *params [[buffer(0)]]) {
        float2 texel = 1.0 / float2(coarse.get_width(), coarse.get_height());
        const float3 weights = float3(0.25, 0.5, 0.25);
        float3 sum = float3(0.0);
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                sum += coarse.sample(linear, in.uv + float2(float(x - 1), float(y - 1)) * texel).rgb * (weights[x] * weights[y]);
            }
        }
        float weight = saturate(loom3dTiltLevel(in.uv.y, params[0]) - params[1].x);
        float noise = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715))));
        return float4(sum + (noise - 0.5) * params[1].y / 255.0, weight);
    }
    """
}

final class TiltShiftPass {
    private(set) var levels: [MTLTexture] = []
    private(set) var pending = false
    private var targetSize = SIMD2<Int>(0, 0)
    private let pass = MTLRenderPassDescriptor()
    static let bytesPerTargetPixel = 4.0 / 3.0

    init() {
        pass.colorAttachments[0].storeAction = .store
    }

    var textureBytes: Int { levels.reduce(0) { $0 + $1.width * $1.height * 4 } }

    func release() {
        levels = []
        targetSize = .zero
        pending = false
    }

    private func prepare(device: MTLDevice, size: SIMD2<Int>, count: Int) -> Bool {
        if size != targetSize {
            levels = []
            targetSize = size
        }
        if levels.count > count { levels.removeLast(levels.count - count) }
        var w = size.x, h = size.y
        for k in 0 ..< count {
            w = (w + 1) / 2
            h = (h + 1) / 2
            guard k >= levels.count else { continue }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let texture = device.makeTexture(descriptor: d) else {
                release()
                return false
            }
            levels.append(texture)
        }
        return levels.count == count
    }

    func encode(_ commands: MTLCommandBuffer, target: MTLTexture, frame: TiltShiftFrame, device: MTLDevice, sampler: MTLSamplerState, wait: Bool) -> Int {
        pending = false
        guard target.usage.contains(.shaderRead), target.pixelFormat == .bgra8Unorm, target.sampleCount == 1 else { return 0 }
        let effect = frame.effect
        let sigma = effect.blur * frame.pixelsPerPoint
        let count = TiltShift3D.levelCount(sigma: sigma, width: target.width, height: target.height)
        guard count > 0 else { return 0 }
        guard let pipelines = TiltShiftPipelines.shared(device, wait: wait) else {
            pending = !TiltShiftPipelines.unavailable(on: device)
            return 0
        }
        guard prepare(device: device, size: SIMD2(target.width, target.height), count: count) else { return 0 }
        var calls = 0
        var source = target
        for level in levels {
            pass.colorAttachments[0].texture = level
            pass.colorAttachments[0].loadAction = .dontCare
            guard let enc = commands.makeRenderCommandEncoder(descriptor: pass) else { return calls }
            enc.setRenderPipelineState(pipelines.down)
            enc.setFragmentTexture(source, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            calls += 1
            source = level
        }
        let shape = F4(effect.focus, effect.band, sigma, Float(count))
        for k in stride(from: count - 1, through: 0, by: -1) {
            let destination = k == 0 ? target : levels[k - 1]
            pass.colorAttachments[0].texture = destination
            pass.colorAttachments[0].loadAction = .load
            guard let enc = commands.makeRenderCommandEncoder(descriptor: pass) else { return calls }
            enc.setRenderPipelineState(pipelines.up)
            enc.setFragmentTexture(levels[k], index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            let params: [F4] = [shape, F4(Float(k), k == 0 ? 1 : 0, 0, 0)]
            enc.setFragmentBytes(params, length: params.count * MemoryLayout<F4>.stride, index: 0)
            for rows in effect.blurredRows(height: destination.height) {
                enc.setScissorRect(MTLScissorRect(x: 0, y: rows.lowerBound, width: destination.width, height: rows.count))
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                calls += 1
            }
            enc.endEncoding()
        }
        return calls
    }
}
