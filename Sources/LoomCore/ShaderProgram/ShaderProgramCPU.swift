import CLoomBridge
import LoomBridge

struct LoomShaderLanes {
    var r = [SIMD4<Float>](repeating: .zero, count: 8 + LoomShaderInput.allCases.count * 4 + 5)
    var started: UInt32 = 15
    var active: UInt32 = 15
    var skipped: UInt32 = 0
    var left: UInt32 = 0
}

public final class LoomShaderMachine {
    public typealias Sampler = (LoomShaderImage, SIMD2<Float>, Float?) -> SIMD4<Float>
    public static let maxRegisters = 262_144
    static let maxLevels = 256
    public let kind: LoomShaderKind
    public let cost: Double
    public let bytes: Int
    let worker: LoomBridgeObject
    private let used: UInt64
    private var changes: UInt64 = 0
    private(set) var lanes = LoomShaderLanes()
    private var sample: Sampler?
    public var sampler: Sampler {
        get { sample ?? { _, _, _ in .zero } }
        set { sample = newValue }
    }

    public init(_ program: LoomShaderProgram) throws {
        let info = try program.compiled()
        var words = [UInt64](repeating: 0, count: 3)
        do {
            worker = try withExtendedLifetime(info) { try LoomBridgeObject(loom_shader_machine(info.id)) }
            guard loom_shader_info(worker.id, &words, 3) == LOOM_BRIDGE_DONE else { throw LoomBridgeError.failed }
        } catch {
            throw LoomShaderProgramError("shader program does not fit the CPU evaluator")
        }
        kind = program.kind
        cost = Double(bitPattern: words[0])
        used = words[1]
        bytes = Int(words[2])
    }

    public func uses(_ input: LoomShaderInput) -> Bool { used & (1 << input.rawValue) != 0 }

    @inline(__always)
    private func update(_ input: LoomShaderInput) -> Int {
        changes |= 1 << (8 + input.rawValue)
        return 8 + 4 * input.rawValue
    }

    public func set(_ input: LoomShaderInput, _ v: SIMD4<Float>) {
        guard uses(input) else { return }
        let at = update(input)
        for k in 0..<min(4, input.type.components) { lanes.r[at + k] = SIMD4(repeating: v[k]) }
    }

    public func set(_ input: LoomShaderInput, _ values: [Float]) {
        guard uses(input) else { return }
        let at = update(input)
        for k in 0..<min(values.count, input.type.components) { lanes.r[at + k] = SIMD4(repeating: values[k]) }
    }

    public func set(_ input: LoomShaderInput, lanes x: SIMD4<Float>, _ y: SIMD4<Float> = .zero, _ z: SIMD4<Float> = .zero, _ w: SIMD4<Float> = .zero) {
        guard uses(input) else { return }
        let at = update(input)
        self.lanes.r[at] = x
        self.lanes.r[at + 1] = y
        self.lanes.r[at + 2] = z
        self.lanes.r[at + 3] = w
    }

    public func setArgument(_ index: Int, _ v: SIMD4<Float>) {
        guard (0..<8).contains(index) else { return }
        changes |= 1 << index
        lanes.r[index] = v
    }

    var callback: LoomShaderSample? { sample == nil ? nil : Self.samplePixel }
    var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }
    private static let samplePixel: LoomShaderSample = { context, image, x, y, hasLevel, level, out in
        let machine = Unmanaged<LoomShaderMachine>.fromOpaque(context).takeUnretainedValue()
        guard let texture = LoomShaderImage(rawValue: Int(image)), let sample = machine.sample else { return }
        let pixel = sample(texture, SIMD2(x, y), hasLevel ? level : nil)
        for i in 0..<4 { out[i] = pixel[i] }
    }

    private func evaluate(_ mode: UInt32) -> SIMD16<Float> {
        var result = SIMD16<Float>.zero
        let state = lanes.r.withUnsafeBytes { inputs in
            withUnsafeMutableBytes(of: &result) { output in
                loom_shader_run(worker.id, changes, inputs.bindMemory(to: Float.self).baseAddress!, inputs.count / 4,
                                mode, output.bindMemory(to: Float.self).baseAddress!, 16, callback, context)
            }
        }
        guard state == LOOM_BRIDGE_DONE else { return .zero }
        changes = 0
        lanes.started = mode == 16 ? 1 : mode
        lanes.active = 0
        return result
    }

    public func place() -> [Float] {
        guard kind == .place else { return [] }
        let v = evaluate(16)
        return (0..<16).map { v[$0] }
    }

    public func run() -> SIMD4<Float> {
        let v = evaluate(1)
        return SIMD4(v[0], v[4], v[8], v[12])
    }

    public func run(_ points: SIMDMask<SIMD4<Int32>>) -> (x: SIMD4<Float>, y: SIMD4<Float>, z: SIMD4<Float>, w: SIMD4<Float>) {
        let mask = SIMD4<UInt32>.zero.replacing(with: SIMD4(1, 2, 4, 8), where: points).wrappedSum()
        let v = evaluate(mask)
        return (v.lowHalf.lowHalf, v.lowHalf.highHalf, v.highHalf.lowHalf, v.highHalf.highHalf)
    }

    @discardableResult
    public func draw(width: Int, height: Int, budget: Double, into pixels: inout [SIMD4<Float>]) -> Bool {
        guard kind == .fill, (1...16_384).contains(width), (1...16_384).contains(height),
              pixels.count == width * height, pixels.count <= 16 << 20, cost.isFinite, budget.isFinite,
              cost * Double(pixels.count) <= budget else { return false }
        let state = lanes.r.withUnsafeBytes { inputs in
            pixels.withUnsafeMutableBytes { output in
                loom_shader_draw(worker.id, changes, inputs.bindMemory(to: Float.self).baseAddress!, inputs.count / 4,
                                 width, output.bindMemory(to: Float.self).baseAddress!, output.count / 4, budget, callback, context)
            }
        }
        if state == LOOM_BRIDGE_DONE { changes = 0 }
        return state == LOOM_BRIDGE_DONE
    }

    package func drawRecords(_ packed: [Float], width: Int, size: SIMD2<Float>, arguments: [SIMD4<Float>], time: Float,
                             into pixels: inout [SIMD4<Float>]) -> Bool {
        guard kind == .instance, cost.isFinite, !packed.isEmpty, packed.count.isMultiple(of: 20), packed.count / 20 <= LoomShaderCode.maxAppInstances,
              (1...16_384).contains(width), !pixels.isEmpty, pixels.count <= 16 << 20, pixels.count.isMultiple(of: width) else { return false }
        var params = [time]
        for v in arguments.prefix(8) { params.append(contentsOf: [v.x, v.y, v.z, v.w]) }
        return pixels.withUnsafeMutableBytes { output in
            loom_shader_records(worker.id, size.x, size.y, width, params, params.count, packed, packed.count,
                                output.bindMemory(to: Float.self).baseAddress!, output.count / 4, callback, context) == LOOM_BRIDGE_DONE
        }
    }
}
