import Foundation
import Metal
import LoomCore

struct LoomShaderInstance: Equatable {
    static let numericFields = LoomShaderInstanceSpec.numericFields
    static let fieldCount = LoomShaderInstanceSpec.fieldCount
    static let floatsPerInstance = LoomShaderInstanceSpec.floatsPerInstance
    static let defaults = LoomShaderInstanceSpec.defaults
    static let limit = LoomShaderInstanceSpec.limit
    static let argumentLimit = LoomShaderInstanceSpec.argumentLimit

    var key: String?
    var values: [Float]
    var cell: Int
    var glyph: String?

    init(values: [Float], cell: Int = 0, glyph: String? = nil, key: String? = nil) {
        self.values = values
        self.cell = cell
        self.glyph = glyph
        self.key = key
    }

    init?(_ value: Value) {
        guard let spec = LoomShaderInstanceSpec(value) else { return nil }
        self.init(values: spec.values, cell: spec.cell, glyph: spec.glyph, key: spec.key)
    }

    static func list(_ value: Value, limit: Int) -> [LoomShaderInstance]? {
        guard case let .list(items) = value, items.count <= limit else { return nil }
        var out: [LoomShaderInstance] = []
        out.reserveCapacity(items.count)
        for item in items {
            if case let .record(r) = item, let trail = r["trail"], trail != .null {
                guard LoomShaderTrail.append(r, trail: trail, to: &out) else { return nil }
            } else {
                guard let instance = LoomShaderInstance(item) else { return nil }
                out.append(instance)
            }
            guard out.count <= limit else { return nil }
        }
        return out
    }

    static func pack(_ instances: [LoomShaderInstance], shown: [[Float]], atlas: LoomShaderTexture?) -> [Float] {
        var out = [Float]()
        out.reserveCapacity(instances.count * floatsPerInstance)
        for (i, instance) in instances.enumerated() {
            let v = i < shown.count ? shown[i] : instance.values
            var x = v[0], y = v[1], w = v[2], h = v[3]
            var rect: [Float] = [0, 0, 1, 1]
            var box: [Float] = [0, 0, 0, 0]
            if let atlas, let cell = atlas.cell(index: instance.cell, glyph: instance.glyph) {
                rect = cell.uv
                box = [cell.offset.0 - cell.size.0 / 2, cell.offset.1 - cell.size.1 / 2, cell.size.0, cell.size.1]
                if w == 0 && h == 0 {
                    w = cell.size.0
                    h = cell.size.1
                    x += cell.offset.0
                    y += cell.offset.1
                }
            }
            out.append(x)
            out.append(y)
            out.append(w)
            out.append(h)
            out.append(v[4])
            out.append(v[5] * .pi / 180)
            out.append(max(0, min(1, v[6])))
            out.append(Float(instance.cell))
            out.append(contentsOf: rect)
            out.append(contentsOf: v[7..<11])
            out.append(contentsOf: box)
        }
        return out
    }
}

final class LoomInstanceMotion {
    private(set) var shown: [[Float]] = []
    private var velocity: [[Float]] = []
    private var from: [[Float]] = []
    private var target: [[Float]] = []
    private(set) var curve: LoomCurve?
    private var elapsed: Double = 0

    var isMoving: Bool { curve != nil }

    func retarget(old: [LoomShaderInstance], new: [LoomShaderInstance], curve: LoomCurve?) {
        let targets = new.map(\.values)
        let zero = [Float](repeating: 0, count: LoomShaderInstance.fieldCount)
        guard let curve, !shown.isEmpty else {
            shown = targets
            from = targets
            target = targets
            velocity = Array(repeating: zero, count: targets.count)
            self.curve = nil
            return
        }
        var index: [String: Int] = [:]
        index.reserveCapacity(old.count)
        for (i, instance) in old.enumerated() { index[instance.key ?? "#\(i)"] = i }
        var starts: [[Float]] = []
        var speeds: [[Float]] = []
        starts.reserveCapacity(new.count)
        speeds.reserveCapacity(new.count)
        for (i, instance) in new.enumerated() {
            if let j = index[instance.key ?? "#\(i)"], j < shown.count {
                starts.append(shown[j])
                speeds.append(j < velocity.count ? velocity[j] : zero)
            } else {
                starts.append(instance.values)
                speeds.append(zero)
            }
        }
        shown = starts
        from = starts
        velocity = speeds
        target = targets
        elapsed = 0
        self.curve = starts == targets ? nil : curve
    }

    func step(_ dt: Double) {
        guard let curve else { return }
        elapsed += dt
        if case let .spring(mass, stiffness, damping, _) = curve.kind {
            guard elapsed >= curve.delay else { return }
            let substeps = max(1, Int((dt * 240).rounded(.up)))
            let h = Float(dt) / Float(substeps)
            let m = Float(max(0.01, mass)), k = Float(stiffness), c = Float(damping)
            var moving = false
            for i in shown.indices {
                for j in 0..<LoomShaderInstance.fieldCount {
                    let goal = target[i][j]
                    var x = shown[i][j], v = velocity[i][j]
                    guard x != goal || v != 0 else { continue }
                    for _ in 0..<substeps {
                        v += (-k * (x - goal) - c * v) / m * h
                        x += v * h
                    }
                    if abs(x - goal) < 0.001 * max(1, abs(goal)), abs(v) < 0.01 * max(1, abs(goal)) {
                        x = goal
                        v = 0
                    } else {
                        moving = true
                    }
                    shown[i][j] = x
                    velocity[i][j] = v
                }
            }
            if !moving { self.curve = nil }
            return
        }
        let total = curve.duration + curve.delay
        if elapsed >= total {
            shown = target
            self.curve = nil
            return
        }
        let p = Float(curve.progress(at: elapsed))
        let previous = shown
        for i in shown.indices {
            for j in 0..<LoomShaderInstance.fieldCount {
                shown[i][j] = from[i][j] + (target[i][j] - from[i][j]) * p
                if dt > 0 { velocity[i][j] = (shown[i][j] - previous[i][j]) / Float(dt) }
            }
        }
    }
}

extension LoomShaderChain {
    static func drawInstances(_ buffer: MTLCommandBuffer, _ pipeline: MTLRenderPipelineState, into target: MTLTexture, uniforms: [Float], data: [Float], count: Int, inputs: [LoomShaderTexture?]) -> Bool {
        let shaders = LoomShaders.shared
        guard let device = shaders.device else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        defer { encoder.endEncoding() }
        guard count > 0 else { return true }
        let length = data.count * MemoryLayout<Float>.size
        guard length > 0, let instances = device.makeBuffer(bytes: data, length: length, options: device.loomUnifiedMemory ? .storageModeShared : .storageModeManaged) else { return false }
        var values = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        encoder.setVertexBuffer(instances, offset: 0, index: 1)
        encoder.setFragmentBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        for index in 0..<2 {
            let input = index < inputs.count ? inputs[index] : nil
            encoder.setFragmentTexture(input?.texture ?? shaders.placeholder, index: 1 + index)
            encoder.setFragmentSamplerState(input?.sampler ?? shaders.defaultSampler, index: index)
        }
        encoder.setFragmentTexture(shaders.placeholder, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        return true
    }
}
