import Foundation

public struct ChartMotion: Equatable {
    public struct PieHover: Equatable {
        public let sliceCount: Int
        public let slice: Int?

        public init(sliceCount: Int, slice: Int?) {
            self.sliceCount = sliceCount
            self.slice = slice
        }

        fileprivate func pop(at index: Int) -> Double { index == slice ? 1 : 0 }
        fileprivate var pops: [Double] { (0..<sliceCount).map(pop) }
    }

    public private(set) var range: ClosedRange<Double>?
    public private(set) var weights: [Double] = []
    public private(set) var targetWeights: [Double] = []
    public private(set) var left: ClosedRange<Double> = 0...1
    public private(set) var right: ClosedRange<Double>?
    public private(set) var piePop: [Double] = []
    private var targetLeft: ClosedRange<Double> = 0...1
    private var targetRight: ClosedRange<Double>?

    public mutating func startRange(from range: ClosedRange<Double>) {
        self.range = range
    }

    public mutating func clearRange() {
        range = nil
    }

    public mutating func aimWeights(visible: [Bool]) {
        targetWeights = visible.map { $0 ? 1 : 0 }
        if weights.count != targetWeights.count { weights = targetWeights }
    }

    public mutating func aimScales(left: ClosedRange<Double>, right: ClosedRange<Double>?) {
        targetLeft = left
        targetRight = right
    }

    public mutating func snapPie(to hover: PieHover) {
        piePop = hover.pops
    }

    public mutating func fitPie(to hover: PieHover) {
        if piePop.count != hover.sliceCount { snapPie(to: hover) }
    }

    public mutating func settle(pie: PieHover? = nil) {
        range = nil
        weights = targetWeights
        left = targetLeft
        right = targetRight
        if let pie { snapPie(to: pie) }
    }

    public func isMoving(toward targetRange: ClosedRange<Double>, pie: PieHover?) -> Bool {
        if let range, Self.distance(range, targetRange) > 0.0001 { return true }
        if weights.count == targetWeights.count {
            for i in weights.indices where abs(weights[i] - targetWeights[i]) > 0.002 { return true }
        }
        if Self.differs(left, from: targetLeft) { return true }
        if let right, let targetRight, Self.differs(right, from: targetRight) { return true }
        if let pie, piePop.count == pie.sliceCount {
            for i in piePop.indices where abs(piePop[i] - pie.pop(at: i)) > 0.005 { return true }
        }
        return false
    }

    public mutating func advance(by elapsed: Double, toward targetRange: ClosedRange<Double>, pie: PieHover?) {
        let factor = 1 - exp(-min(0.05, max(0.001, elapsed)) * 18)
        if let range { self.range = Self.interpolate(range, targetRange, factor) }
        for i in weights.indices where i < targetWeights.count {
            weights[i] += (targetWeights[i] - weights[i]) * factor
        }
        left = Self.interpolate(left, targetLeft, factor)
        right = targetRight.map { Self.interpolate(right ?? $0, $0, factor) }
        if let pie, piePop.count == pie.sliceCount {
            for i in piePop.indices {
                piePop[i] += (pie.pop(at: i) - piePop[i]) * factor
            }
        }
        if !isMoving(toward: targetRange, pie: pie) { settle(pie: pie) }
    }

    private static func distance(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> Double {
        max(abs(a.lowerBound - b.lowerBound), abs(a.upperBound - b.upperBound))
    }

    private static func differs(_ current: ClosedRange<Double>, from target: ClosedRange<Double>) -> Bool {
        distance(current, target) > max(1e-6, target.upperBound - target.lowerBound) * 0.002
    }

    private static func interpolate(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>, _ t: Double) -> ClosedRange<Double> {
        let lower = a.lowerBound + (b.lowerBound - a.lowerBound) * t
        let upper = a.upperBound + (b.upperBound - a.upperBound) * t
        return lower...max(lower + 1e-9, upper)
    }
}
