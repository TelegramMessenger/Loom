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

    func colors(_ machine: LoomShaderMachine, world: RasterQuad3D, normal: RasterQuad3D, base: (F4, F4, F4, F4), screen: (F4, F4),
                local: RasterQuad3D, localNormal: RasterQuad3D, _ points: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        func set(_ input: LoomShaderInput, _ v: RasterQuad3D) { machine.set(input, lanes: v.x, v.y, v.z) }
        set(.surfaceWorld, world)
        set(.surfaceNormal, normal.unit)
        machine.set(.surfaceColor, lanes: base.0, base.1, base.2, base.3)
        set(.surfaceView, (RasterQuad3D(F4(eye, 0)) - world).unit)
        machine.set(.surfaceScreen, lanes: screen.0, screen.1)
        set(.surfaceLocal, local)
        set(.surfaceLocalNormal, localNormal.unit)
        set(.surfaceLocalView, (RasterQuad3D(F4(localEye, 0)) - local).unit)
        let color = machine.run(points)
        return RasterQuad3D(color.x, color.y, color.z)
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

        func holds(_ owner: UInt32, _ row: Int) -> Bool { self.owner == owner && self.row == row }
    }

    private struct Point {
        var world = F3.zero, normal = F3.zero, local = F3.zero, localNormal = F3.zero
        var base = F4.zero
        var x = 0
    }

    private var owners: [SIMD4<UInt32>] = []
    private var top = 0

    func hold(_ owners: [SIMD4<UInt32>], top: Int) { (self.owners, self.top) = (owners, top) }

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
        let material = frame.materials[index], step = material.step, height = RasterLane3D.bandHeight
        var colors = RasterQuad3D(F4.zero)
        guard let machine = machine(index, material) else { return colors }
        if band != y / height {
            band = y / height
            if !blocks.isEmpty { blocks.removeAll(keepingCapacity: true) }
        }
        guard step > 1 || clashes || !blocks.isEmpty else { return shaded(frame, triangle, material, machine, shares, x: x, y: y, seen) }
        let owner = step.trailingZeroBitCount < material.shared ? triangle : .max - UInt32(index), row = y / step
        func finds(_ column: Int) -> Bool {
            if recent[column].holds(owner, row) { return true }
            guard let color = blocks[key(owner, column, y, step)] else { return false }
            recent[column] = Block(owner: owner, row: row, color: color)
            return true
        }
        if step == 1 {
            var points = seen
            for i in 0..<4 where seen[i] && finds(x + i) {
                let color = recent[x + i].color
                (colors.x[i], colors.y[i], colors.z[i], points[i]) = (color.x, color.y, color.z, false)
            }
            guard any(points) else { return colors }
            let made = shaded(frame, triangle, material, machine, shares, x: x, y: y, points)
            for i in 0..<4 where points[i] {
                (colors.x[i], colors.y[i], colors.z[i]) = (made.x[i], made.y[i], made.z[i])
                if clashes { blocks[key(owner, x + i, y, step)] = F4(made[i], 0) }
            }
            return colors
        }
        for i in 0..<4 where seen[i] {
            let column = (x + i) / step
            if !finds(column) {
                var points = [point(frame, triangle, x: x + i, y: y)]
                for next in column + 1..<column + 4 where next * step < frame.width && !finds(next) {
                    if let other = covering(frame, triangle, index, isShared: owner != triangle, x: next * step, y: y) { points.append(point(frame, other, x: next * step, y: y)) }
                }
                for (point, color) in zip(points, shaded(points, material, machine, y: y)) {
                    recent[point.x / step] = Block(owner: owner, row: row, color: color)
                    blocks[key(owner, point.x / step, y, step)] = color
                }
            }
            let color = recent[column].color
            (colors.x[i], colors.y[i], colors.z[i]) = (color.x, color.y, color.z)
        }
        return colors
    }

    private func key(_ owner: UInt32, _ column: Int, _ y: Int, _ step: Int) -> UInt64 {
        UInt64(owner) << 32 | UInt64(column) << 8 | UInt64(y % RasterLane3D.bandHeight / step)
    }

    private func covering(_ frame: RasterFrame3D, _ triangle: UInt32, _ index: Int, isShared: Bool, x: Int, y: Int) -> UInt32? {
        let ids = owners[(y - top) * frame.width + x]
        if any(ids .== triangle + 1) { return triangle }
        guard isShared else { return nil }
        for i in 0..<4 where ids[i] > 0 && frame.surfaces[Int(frame.triangles[Int(ids[i]) - 1].surface)].shader == index { return ids[i] - 1 }
        return nil
    }

    private func point(_ frame: RasterFrame3D, _ triangle: UInt32, x: Int, y: Int) -> Point {
        let t = frame.triangles[Int(triangle)], weight = t.weight + t.weightX * Float(x - Int(t.minX)) + t.weightY * Float(y - Int(t.minY)), sum = weight.sum()
        let s = sum > 0 ? weight / sum : F3(repeating: 1 / 3)
        let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        let p = frame.locals[a.glyph], q = frame.locals[b.glyph], r = frame.locals[c.glyph]
        func mixed(_ a: F3, _ b: F3, _ c: F3) -> F3 { a + (b - a) * s.y + (c - a) * s.z }
        return Point(world: mixed(a.world, b.world, c.world), normal: mixed(a.normal, b.normal, c.normal), local: mixed(p.point, q.point, r.point),
                     localNormal: mixed(p.normal, q.normal, r.normal), base: a.color + (b.color - a.color) * s.y + (c.color - a.color) * s.z, x: x)
    }

    private func shaded(_ points: [Point], _ material: RasterMaterial3D, _ machine: LoomShaderMachine, y: Int) -> [F4] {
        runs += points.count
        let line = (Float(y) + 0.5) / material.viewport.y
        if points.count == 1 {
            let p = points[0]
            return [material.color(machine, world: p.world, normal: p.normal, base: p.base, screen: SIMD2((Float(p.x) + 0.5) / material.viewport.x, line),
                                   local: p.local, localNormal: p.localNormal)]
        }
        func quad(_ part: (Point) -> F3) -> RasterQuad3D {
            var made = RasterQuad3D(F4.zero)
            for (i, p) in points.enumerated() { (made.x[i], made.y[i], made.z[i]) = (part(p).x, part(p).y, part(p).z) }
            return made
        }
        var base = (F4.zero, F4.zero, F4.zero, F4.zero), across = F4.zero
        for (i, p) in points.enumerated() {
            (base.0[i], base.1[i], base.2[i], base.3[i]) = (p.base.x, p.base.y, p.base.z, p.base.w)
            across[i] = (Float(p.x) + 0.5) / material.viewport.x
        }
        let colors = material.colors(machine, world: quad(\.world), normal: quad(\.normal), base: base, screen: (across, F4(repeating: line)),
                                     local: quad(\.local), localNormal: quad(\.localNormal), SIMD4(0, 1, 2, 3) .< Int32(points.count))
        return points.indices.map { F4(colors[$0], 0) }
    }

    private func shaded(_ frame: RasterFrame3D, _ triangle: UInt32, _ material: RasterMaterial3D, _ machine: LoomShaderMachine, _ shares: RasterQuad3D,
                        x: Int, y: Int, _ seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        let t = frame.triangles[Int(triangle)], a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        let p = frame.locals[a.glyph], q = frame.locals[b.glyph], r = frame.locals[c.glyph]
        for i in 0..<4 where seen[i] { runs += 1 }
        func part(_ a: Float, _ b: Float, _ c: Float) -> F4 { F4(repeating: a) + shares.y * (b - a) + shares.z * (c - a) }
        func mixed(_ a: F3, _ b: F3, _ c: F3) -> RasterQuad3D { RasterQuad3D(part(a.x, b.x, c.x), part(a.y, b.y, c.y), part(a.z, b.z, c.z)) }
        return material.colors(machine, world: mixed(a.world, b.world, c.world), normal: mixed(a.normal, b.normal, c.normal),
                               base: (part(a.color.x, b.color.x, c.color.x), part(a.color.y, b.color.y, c.color.y),
                                      part(a.color.z, b.color.z, c.color.z), part(a.color.w, b.color.w, c.color.w)),
                               screen: ((SIMD4(0, 1, 2, 3) + Float(x) + 0.5) / material.viewport.x, F4(repeating: (Float(y) + 0.5) / material.viewport.y)),
                               local: mixed(p.point, q.point, r.point), localNormal: mixed(p.normal, q.normal, r.normal), seen)
    }
}

final class RasterMaterials3D {
    static let work = 5e7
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
