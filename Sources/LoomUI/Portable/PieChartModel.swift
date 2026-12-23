import Foundation

struct PieChartModel<Color: Equatable, Badge: Equatable, Particle: Equatable>: Equatable {
    struct Item: Equatable {
        var id: String
        var count: Int
        var color: Color
        var badge: Badge?
        var particle: Particle?
    }

    var items: [Item] = []
    var text = ""
    var stroke: Color?
    var strokeWidth: CGFloat = 1
    var textColor: Color?
    var labelColor: Color?
    var tooltipTint: Color?
    var dark = false
    var particleScale: CGFloat = 2

    struct Count: Equatable {
        var value: Int
        var time: CGFloat
    }

    func shown(_ item: Item, counting: [String: Count]) -> Int {
        counting[item.id]?.value ?? item.count
    }

    func counts(from previous: Self, counting: [String: Count], animated: Bool) -> [String: Count] {
        var updated = counting
        let old = Dictionary(previous.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for item in items {
            if let prev = old[item.id] {
                guard prev != item else { continue }
                if let c = updated[item.id] {
                    updated[item.id] = Count(value: c.value, time: 0)
                } else if animated {
                    updated[item.id] = Count(value: prev.count, time: 0)
                }
            } else if animated {
                updated[item.id] = Count(value: 0, time: 0)
            }
        }
        if previous.items.isEmpty, !items.isEmpty {
            let average = items.reduce(0) { $0 + CGFloat($1.count) } / CGFloat(items.count)
            let mean = Int(min(9.2e18, average))
            for item in items { updated[item.id] = Count(value: mean, time: 0) }
        }
        let valid = Set(items.map { $0.id })
        return updated.filter { valid.contains($0.key) }
    }

    func stepCount(_ counting: inout [String: Count]) {
        let targets = Dictionary(items.map { ($0.id, $0.count) }, uniquingKeysWith: { a, _ in a })
        for (key, value) in counting {
            guard let target = targets[key] else { continue }
            let d = CGFloat(target - value.value)
            let time = value.time + 0.016 / 3
            let result = d * CGFloat(LoomPieChartSimulation.easeInOut(Double(time)))
            let current = Int(result < 0 ? floor(result) : ceil(result))
            if current == 0 {
                counting[key] = nil
            } else {
                counting[key] = Count(value: value.value + current, time: time)
            }
        }
    }

    func item(at point: CGPoint, size: CGSize, slice: (String) -> LoomPieChartSimulation.SliceRange?) -> Item? {
        guard let id = click(at: point, size: size, slice: slice) else { return nil }
        return items.first { $0.id == id }
    }

    func click(at point: CGPoint, size: CGSize, slice: (String) -> LoomPieChartSimulation.SliceRange?) -> String? {
        let slices = items.compactMap { slice($0.id) }
        return LoomPieChartSimulation.hitSliceId(point: point, size: size, strokeWidth: Double(strokeWidth), slices: slices)
    }
}

struct PieChartLayout {
    let size: CGSize
    let strokeWidth: CGFloat

    static let initialAngle: CGFloat = .pi / 3
    let center = CGPoint(x: 100, y: 100)
    var innerRadius: CGFloat { min(size.width, size.height) / 5 }
    var baseRadius: CGFloat { min(size.width, size.height) / 2 - strokeWidth - 8 }
    private let fontFraction = CGFloat.pi / 4

    func radius(_ index: Int, visibleCount: Int, hover: [CGFloat], frame: Int, count: Int) -> CGFloat {
        var r = baseRadius
        if visibleCount > 1, index < count { r -= 5 * hover[frame * count + index] }
        return max(innerRadius, r)
    }

    private func offset(_ radius: CGFloat) -> CGFloat {
        let diagramRadius = radius - 5
        return diagramRadius / 2 + diagramRadius / 2 * (1 - fontFraction) + 15
    }

    func percentage(_ count: Int, total: CGFloat) -> String? {
        let fraction = CGFloat(count) / total
        return fraction >= 0.04 && fraction != 1 ? "\(Int(CGFloat(count) * 100 / total))%" : nil
    }

    func label(_ middle: CGFloat, _ r: CGFloat) -> (CGFloat, CGPoint) {
        let fontSize = (4 + (r / 7 - 4) * fontFraction).rounded(.down)
        let offset = offset(r)
        return (fontSize, CGPoint(x: center.x + cos(middle) * offset, y: center.y + sin(middle) * offset))
    }

    func tooltipOrigin(_ slice: LoomPieChartSimulation.SliceRange) -> CGPoint {
        let offset = offset(baseRadius)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let angle = CGFloat((slice.start + slice.end) / 2)
        let vector = CGPoint(x: cos(angle), y: sin(angle))
        return CGPoint(x: floor(vector.x * offset + center.x + vector.x * 5), y: floor(vector.y * offset + center.y + vector.y * 5))
    }
}

enum PieChartParticles {
    struct Life {
        var velocity: CGFloat
        var alpha: Float
        var scale: CGFloat
        var duration: TimeInterval { TimeInterval((110 - start) / velocity) }
        var start: CGFloat { 0.4 * 105 }
    }

    struct Track {
        var direction: CGPoint
        var cycle: [Life]

        func point(_ offset: CGFloat) -> CGPoint {
            CGPoint(x: 100 + direction.x * offset, y: 100 + direction.y * offset)
        }

        func frames(_ body: (Life, CGPoint, CGPoint, Double, Double) -> Void) -> TimeInterval {
            let total = cycle.reduce(0) { $0 + $1.duration }
            var t: TimeInterval = 0
            for life in cycle {
                body(life, point(life.start), point(110), t / total, (t + life.duration) / total)
                t += life.duration
            }
            return total
        }
    }

    static let count = 24
    static let instances = 8
    static let lives = 8
    static let delay: TimeInterval = 0.37
    static let lead: TimeInterval = 997

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return z ^ (z >> 31)
        }
    }

    static let tracks: [Track] = {
        var g = Seeded(state: 0x5049_4543_4841_5254)
        return (0..<count / instances).map { i in
            let angle = CGFloat(i) / CGFloat(count) * .pi * 2
            let cycle = (0..<lives).map { _ in
                Life(velocity: CGFloat.random(in: 20.0 ..< 40.0, using: &g), alpha: Float(CGFloat.random(in: 0.1 ..< 0.4, using: &g)), scale: CGFloat.random(in: 0.5 ... 1.0, using: &g) * 0.22)
            }
            return Track(direction: CGPoint(x: cos(angle), y: sin(angle)), cycle: cycle)
        }
    }()
}
