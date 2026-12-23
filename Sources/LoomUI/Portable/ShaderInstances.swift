import LoomCore

struct LoomShaderInstance: Equatable {
    static let numericFields = ["x", "y", "width", "height", "scale", "rotation", "opacity"]
    static let fieldCount = 11
    static let floatsPerInstance = 20
    static let defaults: [Float] = [0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0]
    static let limit: Float = 1_000_000
    static let argumentLimit: Float = 16_777_216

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
        guard case let .record(r) = value else { return nil }
        var v = LoomShaderInstance.defaults
        for (i, name) in LoomShaderInstance.numericFields.enumerated() {
            guard let field = r[name] else { continue }
            guard let d = field.asDouble, d.isFinite else { return nil }
            v[i] = Float(max(-Double(LoomShaderInstance.limit), min(Double(LoomShaderInstance.limit), d)))
        }
        v[6] = max(0, min(1, v[6]))
        if let args = r["args"] {
            guard let list = args.asList, list.count <= 4 else { return nil }
            for (j, a) in list.enumerated() {
                guard let d = a.asDouble, d.isFinite else { return nil }
                v[7 + j] = Float(max(-Double(LoomShaderInstance.argumentLimit), min(Double(LoomShaderInstance.argumentLimit), d)))
            }
        }
        values = v
        if let c = r["cell"] {
            guard let d = c.asDouble, d.isFinite else { return nil }
            cell = Int(max(0, min(65535, d)))
        } else {
            cell = 0
        }
        if let g = r["glyph"] {
            guard case let .string(text) = g, text.utf8.count <= 32 else { return nil }
            glyph = text
        } else {
            glyph = nil
        }
        switch r["key"] {
        case nil, .null?: key = nil
        case let k?: key = k.text
        }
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
