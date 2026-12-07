import Foundation
import LoomCore
import LoomGame

struct NavLimits3D {
    let cells: Int
    let shapes: Int
    let expanded: Int
    let queriesPerSecond: Double
    let workPerSecond: Double

    static func forTrust(_ trust: LoomTrust) -> NavLimits3D {
        switch trust {
        case .untrusted: return NavLimits3D(cells: 65_536, shapes: 512, expanded: 20_000, queriesPerSecond: 120, workPerSecond: 250_000)
        case .user: return NavLimits3D(cells: 262_144, shapes: 4096, expanded: 100_000, queriesPerSecond: 1200, workPerSecond: 2_500_000)
        case .app: return NavLimits3D(cells: 1 << 20, shapes: 16_384, expanded: 400_000, queriesPerSecond: 12_000, workPerSecond: 25_000_000)
        }
    }
}

struct NavBudget3D {
    var queries: Double = 0
    var work: Double = 0
    var last: Double = -1

    mutating func admit(_ limits: NavLimits3D, now: Double) -> Bool {
        if last < 0 {
            queries = limits.queriesPerSecond
            work = limits.workPerSecond
            last = now
        }
        let elapsed = max(0, min(1, now - last))
        last = max(last, now)
        queries = min(limits.queriesPerSecond, queries + elapsed * limits.queriesPerSecond)
        work = min(limits.workPerSecond, work + elapsed * limits.workPerSecond)
        guard queries >= 1, work > 0 else { return false }
        queries -= 1
        return true
    }
}

final class NavGrid3D {
    var spec: Value
    let grid: LoomNavGrid

    init(spec: Value, grid: LoomNavGrid) {
        self.spec = spec
        self.grid = grid
    }

    static func point(_ v: Value?) -> SIMD2<Float>? {
        guard let list = v?.asList, list.count == 2 || list.count == 3 else { return nil }
        guard let x = list[0].clampedFloat(limit: 1e6), let z = list[list.count - 1].clampedFloat(limit: 1e6) else { return nil }
        return SIMD2(x, z)
    }

    static func shape(_ v: Value) -> LoomNavShape? {
        func number(_ v: Value?) -> Float? { v?.clampedFloat(limit: 1e6) }
        if let list = v.asList {
            let n = list.compactMap { number($0) }
            guard n.count == list.count else { return nil }
            switch n.count {
            case 3: return LoomNavShape(circleX: n[0], z: n[1], radius: n[2])
            case 4: return LoomNavShape(boxX: n[0], z: n[1], width: n[2], depth: n[3])
            case 5: return LoomNavShape(boxX: n[0], z: n[1], width: n[2], depth: n[3], degrees: n[4])
            default: return nil
            }
        }
        guard case let .record(r) = v, let x = number(r["x"]), let z = number(r["z"]) else { return nil }
        if let radius = number(r["r"] ?? r["radius"]) { return LoomNavShape(circleX: x, z: z, radius: radius) }
        guard let w = number(r["w"] ?? r["width"]), let d = number(r["d"] ?? r["depth"]) else { return nil }
        return LoomNavShape(boxX: x, z: z, width: w, depth: d, degrees: number(r["rot"] ?? r["rotation"]) ?? 0)
    }

    static func shapes(_ v: Value?, limit: Int) -> [LoomNavShape] {
        guard let list = v?.asList else { return [] }
        var out: [LoomNavShape] = []
        for item in list where out.count < limit {
            if let s = shape(item) { out.append(s) }
        }
        return out
    }

    static func frame(_ r: LoomRecord) -> (origin: SIMD2<Float>, size: SIMD2<Float>, cell: Float)? {
        let origin = point(r["origin"]) ?? SIMD2(0, 0)
        guard let size = point(r["size"]), size.x > 0, size.y > 0 else { return nil }
        let cell = r["cell"]?.clampedFloat(in: 0.05...10) ?? 0.5
        return (origin, size, cell)
    }
}

extension LoomScenePlugin {
    var navLimits: NavLimits3D { NavLimits3D.forTrust(view?.trust ?? .untrusted) }

    func navGrid(_ id: String) -> LoomNavGrid? {
        guard let node = scene.node(id), case let .record(r) = node.spec, r["kind"]?.asString == "navgrid",
              case let .record(spec)? = r["navgrid"] else {
            game.navGrids[id] = nil
            return nil
        }
        let value = Value.record(spec)
        if let cached = game.navGrids[id], cached.spec == value { return cached.grid }
        guard let frame = NavGrid3D.frame(spec) else {
            game.navGrids[id] = nil
            return nil
        }
        let limits = navLimits
        let blocked = NavGrid3D.shapes(spec["blocked"], limit: limits.shapes)
        let open = NavGrid3D.shapes(spec["open"], limit: max(0, limits.shapes - blocked.count))
        if let cached = game.navGrids[id], cached.grid.originX == frame.origin.x, cached.grid.originZ == frame.origin.y,
           cached.grid.sizeX == frame.size.x, cached.grid.sizeZ == frame.size.y, cached.grid.cell == frame.cell {
            cached.grid.update(blocked: blocked, open: open)
            cached.spec = value
            return cached.grid
        }
        guard let grid = LoomNavGrid(originX: frame.origin.x, originZ: frame.origin.y, sizeX: frame.size.x, sizeZ: frame.size.y, cell: frame.cell, maxCells: limits.cells) else {
            game.navGrids[id] = nil
            return nil
        }
        grid.update(blocked: blocked, open: open)
        if game.navGrids[id] == nil && game.navGrids.count >= 8 {
            for key in Array(game.navGrids.keys) where scene.node(key) == nil { game.navGrids[key] = nil }
            if game.navGrids.count >= 8 { game.navGrids.removeAll() }
        }
        game.navGrids[id] = NavGrid3D(spec: value, grid: grid)
        return grid
    }

    func queryNav(_ name: String, _ args: [Value]) -> Value? {
        guard name == "g3d.path" || name == "g3d.reachable" || name == "g3d.nearestFree" else { return nil }
        let limits = navLimits
        guard let id = args.first?.asString, game.navBudget.admit(limits, now: ProcessInfo.processInfo.systemUptime) else { return .null }
        let previous = game.navGrids[id]?.grid
        let before = previous?.work ?? 0
        guard let grid = navGrid(id) else { return .null }
        let base = previous === grid ? before : 0
        defer { game.navBudget.work -= Double(max(0, grid.work - base)) }
        func radius(_ i: Int) -> Float { args.count > i ? args[i].clampedFloat(limit: 1e6) ?? 0 : 0 }
        func pair(_ p: SIMD2<Float>) -> Value { .list([r3(p.x), r3(p.y)]) }
        switch name {
        case "g3d.path":
            guard args.count >= 3, let from = NavGrid3D.point(args[1]), let to = NavGrid3D.point(args[2]),
                  let path = grid.path(from: from, to: to, radius: radius(3), maxExpanded: limits.expanded, smoothingWork: limits.expanded * 2) else { return .null }
            return .list(path.points.map(pair))
        case "g3d.reachable":
            guard args.count >= 3, let from = NavGrid3D.point(args[1]), let to = NavGrid3D.point(args[2]) else { return .null }
            return .bool(grid.reachable(from: from, to: to, radius: radius(3)))
        default:
            guard args.count >= 2, let point = NavGrid3D.point(args[1]), let free = grid.nearestFree(point, radius: radius(2)) else { return .null }
            return pair(free)
        }
    }
}
