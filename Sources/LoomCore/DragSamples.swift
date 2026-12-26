import Foundation

public struct LoomDragSamples {
    static let window: TimeInterval = 0.08

    private var samples: [(time: TimeInterval, point: CGPoint)] = []

    public var last: CGPoint? { samples.last?.point }

    public mutating func add(_ p: CGPoint, at time: TimeInterval) {
        samples.append((time, p))
        if let first = samples.firstIndex(where: { time - $0.time <= Self.window }), first > 0 { samples.removeFirst(first - 1) }
        if samples.count > 32 { samples.removeFirst(samples.count - 32) }
    }

    public func velocity(at time: TimeInterval) -> CGPoint {
        guard let last = samples.last, time - last.time <= Self.window,
              let first = samples.first(where: { last.time - $0.time <= Self.window * 1.5 && $0.time < last.time }) else { return .zero }
        let elapsed = CGFloat(last.time - first.time)
        return CGPoint(x: (last.point.x - first.point.x) / elapsed, y: (last.point.y - first.point.y) / elapsed)
    }
}
