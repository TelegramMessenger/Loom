import CLoomBridge
import Foundation
import LoomGeometry

public struct VectorShadow: Hashable {
    public var dx: Float = 0
    public var dy: Float = 0
    public var blur: Float = 0
    public var color: UInt32 = 0x0000_00ff
    public var isInner = false
    public var isSolid = false
    public var isCutOut = false

    public init() {}

    fileprivate var kind: Int { (isInner ? 1 : 0) + (isSolid ? 2 : 0) + (isCutOut ? 4 : 0) }

    func offset(at place: CGAffineTransform) -> SIMD2<Float> {
        let across = SIMD2(Float(place.a), Float(place.b)) * dx
        return across + SIMD2(Float(place.c), Float(place.d)) * dy
    }
}

public struct VectorEffect: Hashable {
    public static let maxShadows = 8
    public static let maxBlur: Float = 1e4

    public var blur: Float = 0
    public var isLinear = false
    public var drawsSource = true
    public var shadows: [VectorShadow] = []

    public init() {}

    static let maxDeviation: Float = 256

    fileprivate var kind: Int { (isLinear ? 1 : 0) + (drawsSource ? 2 : 0) }

    public static func scale(of place: CGAffineTransform) -> Float {
        let scale = Float(abs(place.a * place.d - place.b * place.c).squareRoot())
        return scale.isFinite ? scale : 0
    }

    public func reach(at place: CGAffineTransform) -> Float {
        let scale = Self.scale(of: place)
        func spread(_ blur: Float) -> Float { 3 * min(blur * scale, Self.maxDeviation) }
        let far = shadows.map { shadow -> Float in
            let offset = shadow.offset(at: place)
            return max(abs(offset.x), abs(offset.y)) + spread(shadow.blur)
        }
        return (far.max() ?? 0) + spread(blur)
    }

    func validate() -> Bool {
        guard blur.isFinite, blur >= 0, blur <= Self.maxBlur, shadows.count <= Self.maxShadows else { return false }
        return shadows.allSatisfy { $0.blur.isFinite && $0.blur >= 0 && $0.blur <= Self.maxBlur && abs($0.dx) < 1e6 && abs($0.dy) < 1e6 }
    }
}

extension VectorEffect {
    private static let mark: [Float] = [8_675_309, 4_242_421]

    static func pack(_ effects: [VectorEffect], _ nodes: [VectorNode]) -> [Float] {
        guard !effects.isEmpty else { return [] }
        var out: [Float] = [Float(effects.count)]
        func signed(_ v: Float) -> [Float] { [max(v, 0), max(-v, 0)] }
        for effect in effects {
            out += [effect.blur, Float(effect.kind), Float(effect.shadows.count)]
            for shadow in effect.shadows {
                out += signed(shadow.dx) + signed(shadow.dy)
                out += [shadow.blur, Float(shadow.color >> 16), Float(shadow.color & 0xffff)]
                out.append(Float(shadow.kind))
            }
        }
        let used = nodes.indices.filter { nodes[$0].effect >= 0 }
        out.append(Float(used.count))
        for index in used { out += [Float(index), Float(nodes[index].effect)] }
        return out + [Float(out.count)] + mark
    }

    static func unpack(_ content: inout VectorContent) {
        let list = content.dashes
        guard list.count > mark.count + 1, Array(list.suffix(mark.count)) == mark else { return }
        let last = list.count - mark.count - 1
        guard let count = whole(list[last]), count > 0, count <= last else { return }
        var at = last - count
        let start = at
        func next() -> Float? {
            guard at < last else { return nil }
            defer { at += 1 }
            return list[at]
        }
        func number() -> Int? { next().flatMap(whole) }
        func signed() -> Float? {
            guard let up = next(), let down = next() else { return nil }
            return up - down
        }
        guard let effectCount = number(), effectCount <= count else { return }
        var effects: [VectorEffect] = [], used: [(node: Int, effect: Int)] = []
        for _ in 0..<effectCount {
            guard let blur = next(), let flags = number(), let shadowCount = number(), shadowCount <= maxShadows else { return }
            var effect = VectorEffect()
            (effect.blur, effect.isLinear, effect.drawsSource) = (blur, flags & 1 != 0, flags & 2 != 0)
            for _ in 0..<shadowCount {
                var shadow = VectorShadow()
                guard let dx = signed(), let dy = signed(), let blur = next(), let high = number(), let low = number(), let kind = number(), high <= 0xffff, low <= 0xffff else { return }
                (shadow.dx, shadow.dy, shadow.blur, shadow.color) = (dx, dy, blur, UInt32(high) << 16 | UInt32(low))
                (shadow.isInner, shadow.isSolid, shadow.isCutOut) = (kind & 1 != 0, kind & 2 != 0, kind & 4 != 0)
                effect.shadows.append(shadow)
            }
            effects.append(effect)
        }
        guard let usedCount = number(), usedCount <= count else { return }
        for _ in 0..<usedCount {
            guard let node = number(), let effect = number(), content.nodes.indices.contains(node), content.nodes[node].group, effect < effects.count else { return }
            used.append((node, effect))
        }
        guard at == last else { return }
        content.dashes = Array(list[..<start])
        content.effects = effects
        for (node, effect) in used { content.nodes[node].effect = Int32(effect) }
    }

    private static func whole(_ value: Float) -> Int? { value >= 0 && value < 1e7 && value == value.rounded() ? Int(value) : nil }
}

public struct VectorEffectBudget {
    public static let whole = 1 << 24
    public static let largestGroup = 3_145_728

    static func work(_ effect: VectorEffect) -> Int { 1 + effect.shadows.count + (effect.blur > 0 ? 3 : 0) }
    public static func largestArea(of effect: VectorEffect) -> Int { min(largestGroup, whole / work(effect)) }

    public private(set) var left: Int

    public init(left: Int = whole) { self.left = left }

    public mutating func spend(_ effect: VectorEffect, width: Int, height: Int, picture: Int = 0) -> Bool {
        let share = max(0, picture) / 16
        let (area, isTooLarge) = width.multipliedReportingOverflow(by: height)
        let work = Self.work(effect)
        guard width > 0, height > 0, !isTooLarge, area <= Self.largestGroup, share <= left, area <= (left - share) / work else { return false }
        left -= area * work + share
        return true
    }
}

public struct VectorEffectPixels {
    public var bgra: [UInt8]
    public let width: Int
    public let height: Int

    public init?(bgra: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, width <= 1 << 14, height <= 1 << 14, bgra.count == width * height * 4 else { return nil }
        (self.bgra, self.width, self.height) = (bgra, width, height)
    }

    public mutating func apply(_ effect: VectorEffect, at place: CGAffineTransform) {
        var numbers = [Double(width), Double(height), place.a, place.b, place.c, place.d, Double(effect.blur), Double(effect.kind)]
        for shadow in effect.shadows { numbers += [Double(shadow.dx), Double(shadow.dy), Double(shadow.blur), Double(shadow.color), Double(shadow.kind)] }
        var drawn = [UInt8](repeating: 0, count: bgra.count)
        guard loom_vector_effect(bgra, bgra.count, numbers, numbers.count, &drawn, drawn.count) == LOOM_BRIDGE_DONE else { return }
        bgra = drawn
    }
}
