import CLoomHost
import Foundation
import LoomCore

enum ShaderFill: String {
    case gradient, aurora, meshGradient, blob

    init?(_ shader: Value) {
        let spec = LoomShaderSpec(shader)
        guard spec.fill, spec.instances == .null else { return nil }
        self.init(rawValue: spec.name)
    }
}

extension Palette {
    func shaderColor(_ value: Value) -> SIMD4<Float> {
        let ink = ink(ColorRef(value), "clear")
        return SIMD4(Float(ink.r), Float(ink.g), Float(ink.b), Float(ink.a))
    }
}

struct ShaderArguments {
    static let unlimited = LoomShaderArguments.unlimited

    var values = [SIMD4<Float>](repeating: .zero, count: LoomShaderArguments.slotCount)

    init(_ list: [Value], _ palette: Palette, limit: Double = LoomShaderArguments.builtinLimit) {
        values = LoomShaderArguments.pack(list, limit: limit, color: palette.shaderColor)
    }

    func ink(_ index: Int) -> Ink? {
        let v = values[index]
        return v.w > 0 ? Ink(Double(v.x), Double(v.y), Double(v.z), Double(v.w)) : nil
    }
}

struct ShaderBlob {
    let ink: Ink
    private let shape: SIMD4<Float>
    private let stack: SIMD4<Float>

    init(_ arguments: ShaderArguments) {
        ink = arguments.ink(0) ?? Ink(1, 1, 1)
        shape = arguments.values[1]
        stack = arguments.values[2]
    }

    var layers: Int { loom_blob_layers(stack.x) }

    func outlines(in size: CGSize, _ radii: Radii = Radii(), at time: Float) -> [[CGPoint]] {
        loom_shader_argument(shape.x, shape.y, shape.z, shape.w)
        loom_shader_argument(stack.x, stack.y, stack.z, stack.w)
        var points = [Double](repeating: 0, count: 4096)
        let result = loom_blob_outline_copy(size.width, size.height, radii.tl, radii.tr, radii.br, radii.bl, time, &points, points.count)
        guard result.layers <= 4, result.vertices <= 512 else { return [] }
        return (0..<result.layers).map { layer in
            (0..<result.vertices).map { vertex in
                let start = 1024 * layer + 2 * vertex
                return CGPoint(x: points[start], y: points[start + 1])
            }
        }
    }

    func opacity(_ depth: Int, _ opacity: Double) -> Double { loom_blob_opacity(depth, stack.z, ink.a * opacity) }
}

extension Painter {
    func passes(_ value: Value) -> [LoomShaderPass] {
        guard value != .null else { return [] }
        let list = LoomShaderPass.list(value, trusted: trusted) {
            LoomShaderArguments.packScalars($0, limit: ShaderArguments.unlimited, color: palette.shaderColor)
        }
        return (list ?? []).filter { pass in
            guard let name = pass.name else { return true }
            return portableFills.shaders[name].map { $0.isEffect || $0.kind == .fill } ?? false
        }
    }
}
