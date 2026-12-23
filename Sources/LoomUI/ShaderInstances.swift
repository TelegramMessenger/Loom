import Foundation
import Metal
import LoomCore

extension LoomShaderInstance {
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
