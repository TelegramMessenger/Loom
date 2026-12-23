import Foundation
import LoomGeometry

public struct LoomFireTimerSpark: Equatable, Sendable {
    public var position: LoomPoint
    public let velocity: LoomPoint
    public let birth: Double
    public let lifetime: Double

    public init(position: LoomPoint, velocity: LoomPoint, birth: Double, lifetime: Double) {
        self.position = position
        self.velocity = velocity
        self.birth = birth
        self.lifetime = lifetime
    }

    public func opacity(at time: Double) -> Double {
        let remaining = max(0, 1 - (time - birth) / lifetime)
        return remaining * remaining
    }
}

public struct LoomFireTimerSparksSimulation: Sendable {
    public private(set) var particles: [LoomFireTimerSpark] = []
    private var previousTime: Double?
    private var birthRemainder: Double = 0

    public init() {}

    public mutating func advance(
        time: Double,
        head: LoomPoint,
        angle: Double,
        random: (UInt32) -> UInt32,
        speedRandom: () -> UInt32
    ) {
        let elapsed = previousTime.map { time - $0 } ?? 1 / 60
        let step = min(1 / 20, max(0, elapsed))
        previousTime = time
        particles.removeAll { time - $0.birth > $0.lifetime }
        for index in particles.indices {
            let velocity = particles[index].velocity
            particles[index].position.x += velocity.x * step
            particles[index].position.y += velocity.y * step
        }

        birthRemainder += step * 60
        let births = Int(birthRemainder)
        birthRemainder -= Double(births)
        for _ in 0 ..< births {
            let offset = (Double(random(140)) - 40) * .pi / 180
            let direction = angle - .pi / 2 + offset
            let speed = (20 + Double(speedRandom()) / Double(UInt32.max) * 4) * 0.3
            let lifetime = 0.4 + Double(random(100)) * 0.01
            let velocity = LoomPoint(x: cos(direction) * speed, y: sin(direction) * speed)
            particles.append(LoomFireTimerSpark(position: head, velocity: velocity, birth: time, lifetime: lifetime))
        }
    }
}
