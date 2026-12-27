import Foundation

public typealias LoomRecord = [String: Value]
public typealias LoomCurve = LoomAnimationTiming

public enum Value: Equatable {
    case null
    case double(Double)
    case string(String)
    case list([Value])
    case record(LoomRecord)

    var text: String { if case let .string(text) = self { text } else { "" } }
    var isTruthy: Bool { self != .null }
    var asDouble: Double? { if case let .double(number) = self { number } else { nil } }
    var asCoordinate: CGFloat? { asDouble.map { CGFloat($0) } }
    var asList: [Value]? { if case let .list(list) = self { list } else { nil } }
}

public struct LoomFieldSite {
    let name: String
    public static func make(_ name: String) -> LoomFieldSite { LoomFieldSite(name: name) }
    func read(_ record: LoomRecord) -> Value { record[name] ?? .null }
}

public struct Insets: Hashable {
    var top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0
}

public enum LoomTiming: Hashable {
    case named(String)
    case bezier(Double, Double, Double, Double)
}

public struct LoomKeyframeTimeline: Hashable {
    var since: Double, from: Double, to: Double, duration: Double, curve: LoomTiming
}

public struct LoomKeyframes {
    public static let shapeTracks: Set<String> = ["strokeStart", "strokeEnd", "lineDashPhase", "lineWidth"]
    var values: [String: [Double]] = [:]
    var lists: [String: [Value]] = [:]
    var since: Double?
    var globalPhase = false
    var offset = 0.0
    var times: [Double]?
    var duration = 1.0
    var repeatCount: Float = 0
    var autoreverse = false
    var delay = 0.0
    var timing = LoomTiming.named("linear")
    var curves: [LoomTiming]?
    var trackCurves: [String: LoomTiming] = [:]
}

struct Random {
    var state: UInt64
    let level: Int

    init(_ seed: UInt64) {
        state = (seed &+ 1) &* 0x9E37_79B9_7F4A_7C15 | 1
        var first = state
        first ^= first >> 31
        level = Int(first % 6)
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    mutating func below(_ limit: Int) -> Int { Int((next() >> 16) % UInt64(limit)) }
    mutating func chance(_ of: Int) -> Bool { below(of) == 0 }
    mutating func share() -> Double { Double(next() >> 11) / 9007199254740992 }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * share() }
    mutating func pick(_ values: [Double]) -> Double { values[below(values.count)] }

    mutating func number(_ low: Double, _ high: Double) -> Double {
        let value = between(low, high)
        if level == 0, chance(5) { return pick([.nan, .infinity, -.infinity, 1e300, -1e300, 5e-324, -0.0, 1e17]) }
        if level == 1, chance(4) { return pick([0, low, high, -high, high * 1000, value.rounded(), 1e-7, -1]) }
        return value
    }
}

struct Clock {
    var now: Double
    let kind: Int

    init(_ random: inout Random) {
        now = random.between(0, 100_000)
        kind = random.below(5)
    }

    mutating func step(_ random: inout Random) -> Double {
        switch kind {
        case 0: 1.0 / 60
        case 1: 1.0 / 120
        case 2: Double(1 + random.below(6)) / 60
        case 3: random.between(0, 0.05)
        default: random.chance(12) ? random.pick([0, -0.01, 0.4, 1.5]) : 1.0 / 120
        }
    }

    mutating func tick(_ random: inout Random) -> Double {
        let before = now
        now += step(&random)
        return now - before
    }
}

struct Record {
    let isLoud: Bool
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    var values = 0
    var frames = 0
    var rests = 0
    var restless = 0
    var endless = 0
    var shortened = 0

    mutating func frame() {
        frames += 1
        if isLoud { print("frame \(frames)") }
    }

    mutating func rest(_ isStill: Bool) {
        if isStill { rests += 1 } else { restless += 1 }
    }

    mutating func add(_ value: Double) {
        let bits = value.isNaN ? 0x7FF8_0000_0000_0000 : value.bitPattern
        hash = (hash ^ bits) &* 0x0000_0100_0000_01B3
        hash ^= hash >> 29
        values += 1
        if isLoud { print("\(values) \(String(bits, radix: 16))") }
    }

    mutating func add(_ value: Bool) { add(value ? 1.0 : 0) }
    mutating func add(_ value: Int) { add(Double(value)) }
    mutating func add(_ value: Double?) { if let value { add(value) } else { add(-77.5) } }
    mutating func add(_ value: CGFloat?) { add(value.map { Double($0) }) }
    mutating func add(_ value: CGPoint) { add(value.x); add(value.y) }
    mutating func add(_ value: CGRect) { add(value.origin); add(value.size.width); add(value.size.height) }
    mutating func add(_ value: CGRect?) { if let value { add(value) } else { add(-77.5) } }
}

#if !canImport(CoreGraphics)
extension CGRect {
    var midX: CGFloat { origin.x + size.width / 2 }
    var midY: CGFloat { origin.y + size.height / 2 }
}
#endif
