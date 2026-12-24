import LoomCore
import LoomSIMD

struct Sprites3D {
    static let maxPerScene = 8

    let name: String
    let place: String
    let count: Int
    let front: Bool
    private(set) var args: [SIMD4<Float>]
    private(set) var shown: [SIMD4<Float>]
    private var from: [SIMD4<Float>] = []
    private var start: Double = -1
    private var duration: Double = 0
    private var curve: LoomCurve?

    init?(_ value: Value?, trust: LoomTrust) {
        guard case let .record(r)? = value, let name = r["name"]?.asString, let place = r["place"]?.asString,
              !name.isEmpty, !place.isEmpty, name.utf8.count <= 200, place.utf8.count <= 200,
              let count = r["instances"]?.asDouble, count.isFinite else { return nil }
        let cap = trust == .app ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances
        self.name = name
        self.place = place
        self.count = Int(max(0, min(Double(cap), count)))
        front = r["depth"]?.asString != "back"
        args = Self.packed(r["args"])
        shown = args
    }

    static func packed(_ value: Value?) -> [SIMD4<Float>] {
        var out = RasterMaterials3D.arguments(Array((value?.asList ?? []).prefix(8)))
        while out.count < 8 { out.append(.zero) }
        return out
    }

    func draws(like other: Sprites3D) -> Bool {
        name == other.name && place == other.place && count == other.count && front == other.front
    }

    mutating func retarget(_ next: [SIMD4<Float>], at time: Double, curve: LoomCurve?, duration: Double) {
        guard next != args else { return }
        if duration > 0 {
            from = shown
            start = time
            self.curve = curve
            self.duration = curve.map { $0.delay + $0.duration } ?? min(duration, 10)
        } else {
            start = -1
            shown = next
        }
        args = next
    }

    mutating func step(at time: Double) -> Bool {
        guard start >= 0 else { return false }
        let elapsed = time - start
        guard duration > 0, elapsed < duration else {
            start = -1
            shown = args
            return false
        }
        let k = curve.map { Float($0.progress(at: elapsed)) } ?? Scene3DModel.ease(elapsed / duration)
        for i in shown.indices { shown[i] = from[i] + (args[i] - from[i]) * k }
        return true
    }

    var packedArgs: [Float] {
        var out = [Float]()
        out.reserveCapacity(32)
        for v in shown { out += [v.x, v.y, v.z, v.w] }
        return out
    }
}
