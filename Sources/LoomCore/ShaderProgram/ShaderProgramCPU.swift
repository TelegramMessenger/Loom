import CLoomBridge
import Foundation
import LoomBridge

// Rust calls back synchronously. Hold the value only for the duration of the
// call, and release the lock before a sampler or visitor can draw again.
final class LoomShaderCallbacks<Value> {
    private let lock = NSLock()
    private var next: UInt64 = 0
    private var values: [UInt64: Value] = [:]

    func withValue<Result>(_ value: Value, _ body: (UInt64) -> Result) -> Result {
        let id = lock.withLock {
            next += 1
            values[next] = value
            return next
        }
        defer { lock.withLock { values[id] = nil } }
        return body(id)
    }

    subscript(id: UInt64) -> Value? { lock.withLock { values[id] } }
}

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

    private static let samplers = LoomShaderCallbacks<LoomShaderMachine>()
    private static let samplePixel: LoomShaderSample = { context, image, x, y, hasLevel, level in
        guard let texture = LoomShaderImage(rawValue: Int(image)), let sample = samplers[context]?.sample else { return LoomShaderColor() }
        let pixel = sample(texture, SIMD2(x, y), hasLevel ? level : nil)
        return LoomShaderColor(r: pixel.x, g: pixel.y, b: pixel.z, a: pixel.w)
    }

    func withSampler<Result>(_ body: (LoomShaderSample?, UInt64) -> Result) -> Result {
        guard sample != nil else { return body(nil, 0) }
        return Self.samplers.withValue(self) { body(Self.samplePixel, $0) }
    }

    private func evaluate(_ mode: UInt32) -> [Float] {
        var result = [Float](repeating: 0, count: 16)
        let state = withSampler { sample, context in
            loom_shader_run(worker.id, changes, lanes.r, lanes.r.count * 4, mode, &result, 16, sample, context)
        }
        guard state == LOOM_BRIDGE_DONE else { return [Float](repeating: 0, count: 16) }
        changes = 0
        lanes.started = mode == 16 ? 1 : mode
        lanes.active = 0
        return result
    }

    public func place() -> [Float] {
        guard kind == .place else { return [] }
        return evaluate(16)
    }

    public func run() -> SIMD4<Float> {
        let v = evaluate(1)
        return SIMD4(v[0], v[4], v[8], v[12])
    }

    public func run(_ points: SIMDMask<SIMD4<Int32>>) -> (x: SIMD4<Float>, y: SIMD4<Float>, z: SIMD4<Float>, w: SIMD4<Float>) {
        let mask = SIMD4<UInt32>.zero.replacing(with: SIMD4(1, 2, 4, 8), where: points).wrappedSum()
        let v = evaluate(mask)
        func channel(_ i: Int) -> SIMD4<Float> { SIMD4(v[i], v[i + 1], v[i + 2], v[i + 3]) }
        return (channel(0), channel(4), channel(8), channel(12))
    }

    @discardableResult
    public func draw(width: Int, height: Int, budget: Double, into pixels: inout [SIMD4<Float>]) -> Bool {
        guard kind == .fill, (1...16_384).contains(width), (1...16_384).contains(height),
              pixels.count == width * height, pixels.count <= 16 << 20, cost.isFinite, budget.isFinite,
              cost * Double(pixels.count) <= budget else { return false }
        let state = withSampler { sample, context in
            loom_shader_draw(worker.id, changes, lanes.r, lanes.r.count * 4, width, &pixels, width * height * 4, budget, sample, context)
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
        let floats = pixels.count * 4
        return withSampler { sample, context in
            loom_shader_records(worker.id, size.x, size.y, width, params, params.count, packed, packed.count, &pixels, floats,
                                sample, context) == LOOM_BRIDGE_DONE
        }
    }
}
