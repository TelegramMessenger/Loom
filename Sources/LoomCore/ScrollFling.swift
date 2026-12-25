import Foundation

public struct LoomScrollFling {
    static let rest = 0.05

    private struct Move {
        let time: Double
        let dx: Double
        let dy: Double
    }

    private struct Course {
        let plan: LoomGlidePlan
        let x: Double
        let y: Double
        var travelled = 0.0
    }

    private var moves: [Move] = []
    private var course: Course?

    public init() {}

    public var isMoving: Bool { course != nil }

    public mutating func track(dx: Double, dy: Double, at now: Double) {
        course = nil
        moves.removeAll { !(0 ... LoomPagingState.velocityWindow).contains(now - $0.time) }
        moves.append(Move(time: now, dx: dx, dy: dy))
    }

    public func velocity(at now: Double) -> (x: Double, y: Double) {
        guard moves.count > 1, let last = moves.last, now - last.time <= Self.rest else { return (0, 0) }
        func speed(_ delta: (Move) -> Double) -> Double {
            LoomPagingState.velocity(at: now, samples: moves.map { LoomPagingState.Sample(timestamp: $0.time, delta: delta($0)) })
        }
        return (speed(\.dx), speed(\.dy))
    }

    public mutating func lift(at now: Double, scale: Double) {
        let (x, y) = velocity(at: now), speed = hypot(x, y)
        stop()
        guard speed > 0 else { return }
        let plan = LoomScrollStretch.Track(furthest: LoomScrollStretch.Track.unbounded, length: 1, start: false, end: false).glide(at: now, from: 0, velocity: speed, scale: scale)
        if plan.finish > now { course = Course(plan: plan, x: x / speed, y: y / speed) }
    }

    public mutating func step(at now: Double) -> (dx: Double, dy: Double)? {
        guard var moving = course else { return nil }
        let travelled = Double(moving.plan.offset(at: now)), moved = travelled - moving.travelled
        moving.travelled = travelled
        course = now < moving.plan.finish ? moving : nil
        return (moving.x * moved, moving.y * moved)
    }

    public mutating func stop() { (moves, course) = ([], nil) }
}
