import LoomCore
import LoomSIMD

struct RasterMaterial3D {
    let node: ObjectIdentifier
    let slot: Int
    let arguments: [SIMD4<Float>]
    let model: (F3, F3, F3)
    let eye: F3
    let localEye: F3
    let light: F3
    let viewport: SIMD2<Float>
    let time: Float
    let scale: Float
    let cost: Double
    let plain: RasterSurface3D
    var triangles = 0..<0
    var blocks = SIMD8<Double>.zero
    var shared = 8
    var step = 1
    var isPlain = false

    var work: Double { work(step: step) }

    func work(step: Int) -> Double { cost * blocks[step.trailingZeroBitCount] }

    func bind(_ machine: LoomShaderMachine) {
        let (x, y, z) = model
        machine.set(.camera, SIMD4(eye, 1))
        machine.set(.light, SIMD4(light, 1))
        machine.set(.viewport, SIMD4(viewport.x, viewport.y, 0, 0))
        machine.set(.time, SIMD4(time, 0, 0, 0))
        machine.set(.scale, SIMD4(scale, 0, 0, 0))
        machine.set(.surfaceModel, [x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z])
        for i in 0..<8 { machine.setArgument(i, i < arguments.count ? arguments[i] : .zero) }
    }

    func color(_ machine: LoomShaderMachine, world: F3, normal: F3, base: F4, screen: SIMD2<Float>, local: F3, localNormal: F3) -> F4 {
        machine.set(.surfaceWorld, SIMD4(world, 0))
        machine.set(.surfaceNormal, RasterLight3D.unit(F4(normal, 0)))
        machine.set(.surfaceColor, base)
        machine.set(.surfaceView, RasterLight3D.unit(F4(eye - world, 0)))
        machine.set(.surfaceScreen, SIMD4(screen.x, screen.y, 0, 0))
        machine.set(.surfaceLocal, SIMD4(local, 0))
        machine.set(.surfaceLocalNormal, RasterLight3D.unit(F4(localNormal, 0)))
        machine.set(.surfaceLocalView, RasterLight3D.unit(F4(localEye - local, 0)))
        return machine.run()
    }
}

final class RasterMaterialLane3D {
    private let programs: [LoomShaderProgram]
    private var machines: [LoomShaderMachine?]
    private var bound: [Int]
    private var recent: [Block] = []
    private var blocks: [UInt64: F4] = [:]
    private var band = -1
    private(set) var runs = 0

    private struct Block {
        var owner = UInt32.max
        var row = -1
        var color = F4.zero
    }

    var bytes: Int {
        machines.reduce(0) { $0 + ($1?.bytes ?? 0) } + recent.capacity * MemoryLayout<Block>.stride
            + blocks.capacity * (MemoryLayout<UInt64>.stride + MemoryLayout<F4>.stride)
    }

    init(_ programs: [LoomShaderProgram]) {
        self.programs = programs
        machines = Array(repeating: nil, count: programs.count)
        bound = Array(repeating: -1, count: programs.count)
    }

    func begin(width: Int) {
        for i in bound.indices { bound[i] = -1 }
        recent.removeAll(keepingCapacity: true)
        recent.append(contentsOf: repeatElement(Block(), count: width))
        (band, runs) = (-1, 0)
    }

    private func machine(_ index: Int, _ material: RasterMaterial3D) -> LoomShaderMachine? {
        let slot = material.slot
        if machines[slot] == nil { machines[slot] = try? LoomShaderMachine(programs[slot]) }
        guard let machine = machines[slot] else { return nil }
        if bound[slot] != index {
            bound[slot] = index
            material.bind(machine)
        }
        return machine
    }

    func colors(_ frame: RasterFrame3D, _ triangle: UInt32, _ index: Int, _ shares: RasterQuad3D, x: Int, y: Int, _ seen: SIMDMask<SIMD4<Int32>>, clashes: Bool) -> RasterQuad3D {
        let material = frame.materials[index], t = frame.triangles[Int(triangle)], step = material.step, height = RasterLane3D.bandHeight
        var colors = RasterQuad3D(F4.zero)
        guard let machine = machine(index, material) else { return colors }
        if band != y / height {
            band = y / height
            if !blocks.isEmpty { blocks.removeAll(keepingCapacity: true) }
        }
        let keeps = step > 1 || clashes || !blocks.isEmpty, row = y / step
        let owner = step.trailingZeroBitCount < material.shared ? triangle : .max - UInt32(index)
        let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        let p = frame.locals[a.glyph], q = frame.locals[b.glyph], r = frame.locals[c.glyph]
        for i in 0..<4 where seen[i] {
            let s = shares[i], column = (x + i) / step, key = UInt64(owner) << 32 | UInt64(column) << 8 | UInt64(y % height / step)
            if keeps {
                if recent[column].owner != owner || recent[column].row != row, let color = blocks[key] {
                    recent[column] = Block(owner: owner, row: row, color: color)
                }
                if recent[column].owner == owner, recent[column].row == row {
                    let color = recent[column].color
                    (colors.x[i], colors.y[i], colors.z[i]) = (color.x, color.y, color.z)
                    continue
                }
            }
            runs += 1
            @inline(__always)
            func mixed(_ a: F3, _ b: F3, _ c: F3) -> F3 { a * s.x + b * s.y + c * s.z }
            let color = material.color(machine, world: mixed(a.world, b.world, c.world), normal: mixed(a.normal, b.normal, c.normal),
                                       base: a.color * s.x + b.color * s.y + c.color * s.z,
                                       screen: SIMD2(Float(x + i) + 0.5, Float(y) + 0.5) / material.viewport,
                                       local: mixed(p.point, q.point, r.point), localNormal: mixed(p.normal, q.normal, r.normal))
            if keeps {
                recent[column] = Block(owner: owner, row: row, color: color)
                blocks[key] = color
            }
            (colors.x[i], colors.y[i], colors.z[i]) = (color.x, color.y, color.z)
        }
        return colors
    }
}

final class RasterMaterials3D {
    static let work = 2e7
    static let margin = 0.75

    private var slots: [String: Int?] = [:]
    private var programs: [LoomShaderProgram] = []
    private var lanes: [RasterMaterialLane3D] = []
    private(set) var machines: [LoomShaderMachine] = []
    private var steps: [ObjectIdentifier: Int] = [:]
    private var plain: Set<ObjectIdentifier> = []
    private var share = work

    var bytes: Int { machines.reduce(0) { $0 + $1.bytes } + lanes.reduce(0) { $0 + $1.bytes } }
    var runs: Int { lanes.reduce(0) { $0 + $1.runs } }

    func machine(_ name: String, kind: LoomShaderKind, in scene: Scene3DModel) -> LoomShaderMachine? {
        slot(name, kind: kind, in: scene).map { machines[$0] }
    }

    func slot(_ name: String, kind: LoomShaderKind = .material, in scene: Scene3DModel) -> Int? {
        if let known = slots[name] { return known }
        guard let program = scene.portableMaterials[name], program.kind == kind, let machine = try? LoomShaderMachine(program) else {
            slots[name] = .some(nil)
            return nil
        }
        slots[name] = programs.count
        programs.append(program)
        machines.append(machine)
        lanes = []
        return programs.count - 1
    }

    func settle(_ materials: inout [RasterMaterial3D]) {
        let before = share, order = materials.indices.map { (at: $0, least: materials[$0].work(step: RasterLane3D.bandHeight)) }.sorted { $0.least > $1.least }
        for (at, least) in order { materials[at].isPlain = !(least <= Self.work) || plain.contains(materials[at].node) }
        var sum = order.reduce(0) { materials[$1.at].isPlain ? $0 : $0 + $1.least }
        for (at, least) in order where sum > Self.work && !materials[at].isPlain {
            materials[at].isPlain = true
            sum -= least
        }
        for (at, least) in order.reversed() where materials[at].isPlain && sum + least <= Self.work * Self.margin {
            materials[at].isPlain = false
            sum += least
        }
        share = Self.work
        while share > 1, share > before && fit(&materials, remembering: false) > Self.work * Self.margin || fit(&materials, remembering: true) > Self.work { share /= 2 }
        plain = Set(materials.lazy.filter(\.isPlain).map(\.node))
        steps = Dictionary(materials.lazy.filter { $0.step > 1 }.map { ($0.node, $0.step) }, uniquingKeysWith: max)
    }

    private func fit(_ materials: inout [RasterMaterial3D], remembering: Bool) -> Double {
        let largest = RasterLane3D.bandHeight
        var sum = 0.0
        for i in materials.indices where !materials[i].isPlain {
            let known = remembering ? steps[materials[i].node] ?? 1 : 1
            materials[i].step = 1
            while materials[i].step < largest, materials[i].work > share * (materials[i].step < known ? Self.margin : 1) { materials[i].step *= 2 }
            sum += materials[i].work
        }
        return sum
    }

    static func isFlat(_ machine: LoomShaderMachine) -> Bool {
        ![LoomShaderInput.surfaceWorld, .surfaceView, .surfaceScreen, .surfaceLocal, .surfaceLocalView].contains { machine.uses($0) }
    }

    func lanes(_ count: Int, width: Int) -> [RasterMaterialLane3D] {
        while lanes.count < count { lanes.append(RasterMaterialLane3D(programs)) }
        for lane in lanes { lane.begin(width: width) }
        return lanes
    }

    static func arguments(_ values: [Value]) -> [SIMD4<Float>] {
        func number(_ v: Value) -> Float { Float(max(-1e6, min(1e6, v.asDouble ?? 0))) }
        return values.prefix(8).map { value in
            switch value {
            case .int, .double, .bool: return SIMD4(number(value), 0, 0, 0)
            case let .list(items):
                var out = SIMD4<Float>(0, 0, 0, 0)
                for (i, item) in items.prefix(4).enumerated() { out[i] = number(item) }
                return out
            case .string:
                let c = SceneColor3D.packed(value, 0)
                return SIMD4(Float(c & 255), Float((c >> 8) & 255), Float((c >> 16) & 255), Float(c >> 24)) / 255
            default: return SIMD4(0, 0, 0, 0)
            }
        }
    }

    static func inverse(_ m: (F3, F3, F3)) -> (F3, F3, F3) {
        let (a, b, c) = m
        let r0 = simd_cross(b, c), r1 = simd_cross(c, a), r2 = simd_cross(a, b)
        let d = (a * r0).sum()
        let k: Float = abs(d) > 1e-12 ? 1 / d : 0
        let x = r0 * k, y = r1 * k, z = r2 * k
        return (F3(x.x, y.x, z.x), F3(x.y, y.y, z.y), F3(x.z, y.z, z.z))
    }
}
