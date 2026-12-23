import Foundation
import LoomGeometry
import Metal
import LoomCore

struct LoomShaderPass: Hashable {
    var name: String?
    var radius: Float
    var radiusY: Float
    var args: [Float]
    var scale: Float
    var scaleY: Float
    var extendsEdges: Bool
    var within: SIMD4<Float>?
    var linearLight = false
    var pointerSlot: Int?

    static let maxCount = 8
    static let maxRadius: Float = 100
    static let minScale: Float = 0.125
    static let fields: Set<String> = ["blur", "shader", "args", "scale", "edge", "within", "linear", "pointer"]

    static func list(_ value: Value, trusted: Bool, theme: LoomTheme, space: CGColorSpace) -> [LoomShaderPass]? {
        guard case let .list(items) = value, items.count <= maxCount else { return nil }
        var out: [LoomShaderPass] = []
        out.reserveCapacity(items.count)
        for item in items {
            guard let pass = LoomShaderPass(item, trusted: trusted, theme: theme, space: space) else { return nil }
            out.append(pass)
        }
        return out
    }

    init(name: String?, radius: Float, radiusY: Float? = nil, args: [Float], scale: Float, scaleY: Float? = nil, extendsEdges: Bool = false, within: SIMD4<Float>? = nil, linearLight: Bool = false) {
        self.name = name
        self.radius = radius
        self.radiusY = radiusY ?? radius
        self.args = args
        self.scale = scale
        self.scaleY = scaleY ?? scale
        self.extendsEdges = extendsEdges || within != nil
        self.within = within
        self.linearLight = linearLight
    }

    static func rect(_ value: Value?) -> SIMD4<Float>?? {
        guard let value else { return .some(nil) }
        guard case let .list(items) = value, items.count == 4 else { return nil }
        let numbers = items.compactMap(\.asDouble)
        guard numbers.count == 4, numbers.allSatisfy(\.isFinite), numbers[2] > 0, numbers[3] > 0 else { return nil }
        return .some(SIMD4(Float(numbers[0]), Float(numbers[1]), Float(numbers[2]), Float(numbers[3])))
    }

    static func axes(_ value: Value?, fallback: Double) -> (Double, Double)? {
        guard let value else { return (fallback, fallback) }
        if case let .list(items) = value {
            guard items.count == 2, let x = items[0].asDouble, let y = items[1].asDouble, x.isFinite, y.isFinite else { return nil }
            return (x, y)
        }
        guard let d = value.asDouble, d.isFinite else { return nil }
        return (d, d)
    }

    init?(_ value: Value, trusted: Bool, theme: LoomTheme, space: CGColorSpace) {
        guard case let .record(fields) = value else { return nil }
        for key in fields.keys where !LoomShaderPass.fields.contains(key) { return nil }
        guard let requestedScale = LoomShaderPass.axes(fields["scale"], fallback: 1) else { return nil }
        let minScale = Double(LoomShaderPass.minScale)
        scale = Float(max(minScale, min(1, requestedScale.0)))
        scaleY = Float(max(minScale, min(1, requestedScale.1)))
        switch (fields["blur"], fields["shader"]) {
        case let (radius?, nil):
            guard fields["args"] == nil, fields["pointer"] == nil, let r = LoomShaderPass.axes(radius, fallback: 0),
                  let rect = LoomShaderPass.rect(fields["within"]) else { return nil }
            switch fields["edge"] {
            case nil, .string("clear")?: extendsEdges = rect != nil
            case .string("extend")?: extendsEdges = true
            default: return nil
            }
            switch fields["linear"] {
            case nil, .bool(false)?: linearLight = false
            case .bool(true)?: linearLight = true
            default: return nil
            }
            within = rect
            name = nil
            let maxRadius = Double(LoomShaderPass.maxRadius)
            self.radius = Float(max(0, min(maxRadius, r.0)))
            radiusY = Float(max(0, min(maxRadius, r.1)))
            args = []
        case let (nil, .string(shader)?):
            guard trusted, fields["edge"] == nil, fields["within"] == nil, fields["linear"] == nil, !shader.isEmpty, shader.utf8.count <= 200 else { return nil }
            let values = fields["args"].map { $0.asList ?? [] } ?? []
            guard values.count <= 8 else { return nil }
            name = shader
            radius = 0
            radiusY = 0
            extendsEdges = false
            args = LoomShaderState.pack(values, theme: theme, space: space)
            if let slot = fields["pointer"] {
                guard let index = slot.asInt, index >= 0, index < 8 else { return nil }
                pointerSlot = index
            }
        default:
            return nil
        }
    }

    static func inject(_ value: SIMD4<Float>, into passes: inout [LoomShaderPass]) -> Bool {
        var changed = false
        for i in passes.indices {
            guard let slot = passes[i].pointerSlot, passes[i].args.count >= slot * 4 + 4 else { continue }
            let offset = slot * 4
            let values: [Float] = [value.x, value.y, value.z, value.w]
            for j in 0..<4 where passes[i].args[offset + j] != values[j] {
                passes[i].args[offset + j] = values[j]
                changed = true
            }
        }
        return changed
    }

    func sameShape(_ other: LoomShaderPass) -> Bool {
        name == other.name && scale == other.scale && scaleY == other.scaleY && extendsEdges == other.extendsEdges && linearLight == other.linearLight
            && (within == nil) == (other.within == nil) && args.count == other.args.count
    }

    static func mix(_ a: [LoomShaderPass], _ b: [LoomShaderPass], _ t: Float) -> [LoomShaderPass] {
        guard a.count == b.count else { return b }
        var out = b
        for i in out.indices where a[i].sameShape(b[i]) {
            out[i].radius = a[i].radius + (b[i].radius - a[i].radius) * t
            out[i].radiusY = a[i].radiusY + (b[i].radiusY - a[i].radiusY) * t
            if let from = a[i].within, let to = b[i].within { out[i].within = from + (to - from) * t }
            for j in out[i].args.indices { out[i].args[j] = a[i].args[j] + (b[i].args[j] - a[i].args[j]) * t }
        }
        return out
    }

    static func blurTaps(sigma: Float) -> [Float] {
        guard sigma > 0.01 else { return [0, 1] }
        let reach = min(126, Int((sigma * 3).rounded(.up)))
        var weights = [Float](repeating: 0, count: reach + 1)
        var total: Float = 0
        for k in 0...reach {
            let w = Float(exp(-Double(k * k) / Double(2 * sigma * sigma)))
            weights[k] = w
            total += k == 0 ? w : 2 * w
        }
        var taps: [Float] = [0, weights[0] / total]
        var k = 1
        while k <= reach {
            let w1 = weights[k]
            let w2 = k + 1 <= reach ? weights[k + 1] : 0
            let w = w1 + w2
            taps.append((Float(k) * w1 + Float(k + 1) * w2) / w)
            taps.append(w / total)
            k += 2
        }
        return taps
    }
}

final class LoomPassTexturePool {
    static let shared = LoomPassTexturePool()
    static let byteLimit = 64 << 20
    static let idleLimit = 16 << 20
    private let lock = NSLock()
    private var idle: [MTLTexture] = []
    private(set) var bytes = 0
    private var idleBytes = 0
    private(set) var created = 0

    static func cost(_ t: MTLTexture) -> Int { t.width * t.height * 4 }

    var idleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return idle.count
    }

    func acquire(width: Int, height: Int, device: MTLDevice) -> MTLTexture? {
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let i = idle.firstIndex(where: { $0.width == width && $0.height == height }) {
            let t = idle.remove(at: i)
            idleBytes -= Self.cost(t)
            return t
        }
        let cost = width * height * 4
        while bytes + cost > Self.byteLimit, !idle.isEmpty {
            let t = idle.removeFirst()
            bytes -= Self.cost(t)
            idleBytes -= Self.cost(t)
        }
        guard bytes + cost <= Self.byteLimit else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        bytes += cost
        created += 1
        return t
    }

    func release(_ textures: [MTLTexture]) {
        guard !textures.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        for t in textures {
            idle.append(t)
            idleBytes += Self.cost(t)
        }
        while idleBytes > Self.idleLimit, !idle.isEmpty {
            let t = idle.removeFirst()
            bytes -= Self.cost(t)
            idleBytes -= Self.cost(t)
        }
    }

    func drain() {
        lock.lock()
        defer { lock.unlock() }
        for t in idle { bytes -= Self.cost(t) }
        idle.removeAll()
        idleBytes = 0
    }
}

final class LoomPassSource {
    private let pool: LoomPassTexturePool
    private var key: Int?
    private(set) var texture: MTLTexture?
    private(set) var draws = 0
    private(set) var reuses = 0

    init(pool: LoomPassTexturePool = .shared) {
        self.pool = pool
    }

    deinit {
        if let texture { pool.release([texture]) }
    }

    func target(width: Int, height: Int, key: Int, device: MTLDevice) -> (texture: MTLTexture, fresh: Bool)? {
        if self.key == key, let texture, texture.width == width, texture.height == height {
            reuses += 1
            return (texture, false)
        }
        if let texture, texture.width != width || texture.height != height {
            pool.release([texture])
            self.texture = nil
        }
        guard let made = texture ?? pool.acquire(width: width, height: height, device: device) else { return nil }
        texture = made
        self.key = nil
        return (made, true)
    }

    func drawn(_ key: Int) {
        self.key = key
        draws += 1
    }
}

enum LoomShaderChain {
    struct Step {
        let pipeline: MTLRenderPipelineState?
        let pass: LoomShaderPass
    }

    struct Builtins {
        let blur: MTLRenderPipelineState
        let copy: MTLRenderPipelineState
    }

    static let maxSigma: Float = 40

    static func resolve(_ passes: [LoomShaderPass], library: Int?) -> [Step]? {
        let shaders = LoomShaders.shared
        var steps: [Step] = []
        steps.reserveCapacity(passes.count)
        for pass in passes {
            if let name = pass.name {
                guard let p = shaders.pipeline(name, library: library), !shaders.tripped.contains("\(library ?? 0):\(name)") else { return nil }
                steps.append(Step(pipeline: p, pass: pass))
            } else {
                steps.append(Step(pipeline: nil, pass: pass))
            }
        }
        return steps
    }

    private final class Frame {
        let device: MTLDevice
        let pool: LoomPassTexturePool
        var leased: [MTLTexture] = []
        var spare: [MTLTexture] = []

        init(device: MTLDevice, pool: LoomPassTexturePool) {
            self.device = device
            self.pool = pool
        }

        func take(_ w: Int, _ h: Int) -> MTLTexture? {
            if let i = spare.firstIndex(where: { $0.width == w && $0.height == h }) { return spare.remove(at: i) }
            guard let t = pool.acquire(width: w, height: h, device: device) else { return nil }
            leased.append(t)
            return t
        }

        func give(_ t: MTLTexture) {
            if leased.contains(where: { $0 === t }) { spare.append(t) }
        }
    }

    static func uniforms(size: CGSize, scale: CGFloat, time: Float, args: [Float], contentScale: CGFloat, sourceScale: CGFloat, target: MTLTexture) -> [Float] {
        [Float(size.width), Float(size.height), time, Float(scale)] + args + [Float(contentScale), Float(sourceScale), Float(target.width), Float(target.height)]
    }

    static func draw(_ buffer: MTLCommandBuffer, _ pipeline: MTLRenderPipelineState, into target: MTLTexture, uniforms: [Float], content: MTLTexture?, source: MTLTexture?, inputs: [LoomShaderTexture?], blur: [Float]? = nil) -> Bool {
        let shaders = LoomShaders.shared
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var values = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        if var blur {
            encoder.setFragmentBytes(&blur, length: blur.count * MemoryLayout<Float>.size, index: 1)
        }
        encoder.setFragmentTexture(content ?? shaders.placeholder, index: 0)
        for index in 0..<2 {
            let input = index < inputs.count ? inputs[index] : nil
            encoder.setFragmentTexture(input?.texture ?? shaders.placeholder, index: 1 + index)
            encoder.setFragmentSamplerState(input?.sampler ?? shaders.defaultSampler, index: index)
        }
        encoder.setFragmentTexture(source ?? shaders.placeholder, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        return true
    }

    static func blurUniform(direction: (Float, Float), sigma: Float, extendsEdges: Bool = false, within: SIMD4<Float>? = nil, linearLight: Bool = false) -> [Float] {
        let taps = LoomShaderPass.blurTaps(sigma: sigma)
        var out = [Float](repeating: 0, count: 4 + 128 + 8)
        out[0] = direction.0
        out[1] = direction.1
        out[2] = Float(taps.count / 2)
        out[3] = extendsEdges ? 1 : 0
        for (i, v) in taps.prefix(128).enumerated() { out[4 + i] = v }
        if let within {
            out[132] = within.x
            out[133] = within.y
            out[134] = within.z
            out[135] = within.w
        }
        out[136] = linearLight ? 1 : 0
        return out
    }

    static func normalizedWithin(_ rect: SIMD4<Float>?, size: CGSize) -> SIMD4<Float>? {
        guard let rect, size.width > 0, size.height > 0 else { return nil }
        let w = Float(size.width), h = Float(size.height)
        let minX = max(0, min(1, rect.x / w)), minY = max(0, min(1, rect.y / h))
        let maxX = max(minX, min(1, (rect.x + rect.z) / w)), maxY = max(minY, min(1, (rect.y + rect.w) / h))
        guard maxX > minX, maxY > minY else { return nil }
        return SIMD4(minX, minY, maxX, maxY)
    }

    static func encode(queue: MTLCommandQueue, pipeline: MTLRenderPipelineState, builtins: Builtins, target: MTLTexture, size: CGSize, scale: CGFloat, time: Float, args: [Float], texture: MTLTexture?, inputs: [LoomShaderTexture?], steps: [Step], pool: LoomPassTexturePool = .shared) -> MTLCommandBuffer? {
        encode(queue: queue, builtins: builtins, target: target, size: size, scale: scale, time: time, source: texture, inputs: inputs, steps: steps, pool: pool) { buffer, output in
            draw(buffer, pipeline, into: output, uniforms: uniforms(size: size, scale: scale, time: time, args: args, contentScale: scale, sourceScale: scale, target: output), content: texture, source: texture, inputs: inputs)
        }
    }

    static func encode(queue: MTLCommandQueue, builtins: Builtins?, target: MTLTexture, size: CGSize = .zero, scale: CGFloat = 1, time: Float = 0, source: MTLTexture? = nil, inputs: [LoomShaderTexture?], steps: [Step], pool: LoomPassTexturePool = .shared, cachedSource: (cache: LoomPassSource, key: Int)? = nil, first: (MTLCommandBuffer, MTLTexture) -> Bool) -> MTLCommandBuffer? {
        guard let device = LoomShaders.shared.device, let buffer = queue.makeCommandBuffer() else { return nil }
        let frame = Frame(device: device, pool: pool)
        let pw = target.width, ph = target.height
        let noArgs = [Float](repeating: 0, count: 32)
        var ok = true
        func fail() -> MTLCommandBuffer? {
            pool.release(frame.leased)
            return nil
        }
        let directToTarget = steps.isEmpty
        var current: MTLTexture
        if !directToTarget, builtins != nil, let cachedSource {
            guard let held = cachedSource.cache.target(width: pw, height: ph, key: cachedSource.key, device: device) else { return fail() }
            current = held.texture
            if held.fresh {
                ok = first(buffer, current)
                guard ok else { return fail() }
                cachedSource.cache.drawn(cachedSource.key)
            }
        } else {
            guard directToTarget || builtins != nil, let made = directToTarget ? target : frame.take(pw, ph) else { return fail() }
            current = made
            ok = first(buffer, current)
            guard ok else { return fail() }
        }
        guard let builtins else {
            if inputs.contains(where: { $0 != nil }) { buffer.addCompletedHandler { _ in withExtendedLifetime(inputs) {} } }
            return buffer
        }
        var stepIndex = 0
        while ok, stepIndex < steps.count {
            let step = steps[stepIndex]
            let last = stepIndex == steps.count - 1
            stepIndex += 1
            let sx = CGFloat(step.pass.scale), sy = CGFloat(step.pass.scaleY)
            if let pipeline = step.pipeline {
                let w = max(1, Int((CGFloat(pw) * sx).rounded())), h = max(1, Int((CGFloat(ph) * sy).rounded()))
                let output = last && w == pw && h == ph ? target : frame.take(w, h)
                guard let output else { return fail() }
                let contentScale = scale * CGFloat(current.width) / CGFloat(pw)
                ok = draw(buffer, pipeline, into: output, uniforms: uniforms(size: size, scale: scale * CGFloat(w) / CGFloat(pw), time: time, args: step.pass.args, contentScale: contentScale, sourceScale: scale, target: output), content: current, source: source, inputs: inputs)
                frame.give(current)
                current = output
                continue
            }
            let sigmaPoints = (step.pass.radius, step.pass.radiusY)
            guard max(sigmaPoints.0, sigmaPoints.1) * Float(scale) > 0.01 else { continue }
            let edge = step.pass.extendsEdges
            while max(sigmaPoints.0 * Float(current.width) / Float(pw), sigmaPoints.1 * Float(current.height) / Float(ph)) * Float(scale) > maxSigma, current.width > 2, current.height > 2 {
                guard let half = frame.take(max(1, current.width / 2), max(1, current.height / 2)) else { return fail() }
                ok = draw(buffer, builtins.copy, into: half, uniforms: uniforms(size: size, scale: scale, time: time, args: noArgs, contentScale: scale, sourceScale: scale, target: half), content: current, source: nil, inputs: [])
                frame.give(current)
                current = half
            }
            let outW = max(1, min(current.width, Int((CGFloat(pw) * sx).rounded())))
            let outH = max(1, min(current.height, Int((CGFloat(ph) * sy).rounded())))
            guard let horizontal = frame.take(outW, current.height) else { return fail() }
            let sigmaX = sigmaPoints.0 * Float(scale) * Float(current.width) / Float(pw)
            ok = ok && draw(buffer, builtins.blur, into: horizontal, uniforms: uniforms(size: size, scale: scale, time: time, args: noArgs, contentScale: scale, sourceScale: scale, target: horizontal), content: current, source: nil, inputs: [], blur: blurUniform(direction: (1, 0), sigma: sigmaX, extendsEdges: edge, within: normalizedWithin(step.pass.within, size: size), linearLight: step.pass.linearLight))
            frame.give(current)
            let toTarget = last && outW == pw && outH == ph
            guard let vertical = toTarget ? target : frame.take(outW, outH) else { return fail() }
            let sigmaY = sigmaPoints.1 * Float(scale) * Float(horizontal.height) / Float(ph)
            ok = ok && draw(buffer, builtins.blur, into: vertical, uniforms: uniforms(size: size, scale: scale, time: time, args: noArgs, contentScale: scale, sourceScale: scale, target: vertical), content: horizontal, source: nil, inputs: [], blur: blurUniform(direction: (0, 1), sigma: sigmaY, extendsEdges: edge, linearLight: step.pass.linearLight))
            frame.give(horizontal)
            current = vertical
        }
        guard ok else { return fail() }
        if current !== target {
            ok = draw(buffer, builtins.copy, into: target, uniforms: uniforms(size: size, scale: scale, time: time, args: noArgs, contentScale: scale, sourceScale: scale, target: target), content: current, source: nil, inputs: [])
            guard ok else { return fail() }
        }
        let leased = frame.leased
        let retained = inputs
        buffer.addCompletedHandler { _ in
            withExtendedLifetime(retained) {}
            pool.release(leased)
        }
        return buffer
    }
}
