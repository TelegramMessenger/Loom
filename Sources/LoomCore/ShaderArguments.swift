public enum LoomShaderArguments {
    public static let slotCount = 8
    public static let scalarCount = slotCount * 4
    public static let builtinLimit: Double = 1e6
    public static let unlimited = Double(Float.greatestFiniteMagnitude)

    public static func limit(trusted: Bool, unlimited: Bool = false) -> Double {
        trusted ? (unlimited ? Self.unlimited : builtinLimit) : Double(LoomShaderCode.maxUntrustedArgument)
    }

    public static func instanceLimit(trusted: Bool) -> Int {
        trusted ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances
    }

    public static func clampInstanceCount(_ count: Double, trusted: Bool) -> Int {
        guard count.isFinite else { return 0 }
        return Int(max(0, min(Double(instanceLimit(trusted: trusted)), count)))
    }

    public static func pack(_ values: [Value], limit: Double = builtinLimit, color: (Value) -> SIMD4<Float>) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>](repeating: .zero, count: slotCount)
        let bound = limit.isFinite && limit >= 0 ? limit : Self.unlimited
        let range = -bound...bound
        for (i, value) in values.prefix(slotCount).enumerated() {
            switch value {
            case .int, .double, .bool:
                out[i].x = value.clampedFloat(in: range) ?? 0
            case let .list(items):
                for (j, item) in items.prefix(4).enumerated() {
                    out[i][j] = item.clampedFloat(in: range) ?? 0
                }
            case .string:
                out[i] = color(value)
            default:
                break
            }
        }
        return out
    }

    public static func packScalars(_ values: [Value], limit: Double = unlimited, color: (Value) -> SIMD4<Float>) -> [Float] {
        let packed = pack(values, limit: limit, color: color)
        var out = [Float]()
        out.reserveCapacity(scalarCount)
        for v in packed {
            out.append(v.x)
            out.append(v.y)
            out.append(v.z)
            out.append(v.w)
        }
        return out
    }

    public static func blend(_ from: [SIMD4<Float>], _ to: [SIMD4<Float>], _ t: Float) -> [SIMD4<Float>] {
        var shown = from
        for i in 0..<min(from.count, to.count) {
            shown[i] += (to[i] - from[i]) * t
        }
        return shown
    }

    public static func inject(_ argument: SIMD4<Float>, at index: Int, into packed: inout [Float]) {
        let offset = index * 4
        guard index >= 0, offset + 3 < packed.count else { return }
        packed[offset] = argument.x
        packed[offset + 1] = argument.y
        packed[offset + 2] = argument.z
        packed[offset + 3] = argument.w
    }
}
