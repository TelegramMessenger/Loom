import Foundation

struct FireTimerGeometry: Equatable {
    var side: CGFloat
    var origin: CGPoint
    var radius: CGFloat

    var center: CGPoint { CGPoint(x: side / 2, y: side / 2) }

    func head(_ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    static func make(_ size: CGSize, lineWidth: CGFloat) -> FireTimerGeometry {
        let diameter = size.width - 8
        let side = diameter + 7
        return FireTimerGeometry(side: side, origin: CGPoint(x: size.width - side, y: ((size.height - side) / 2).rounded()), radius: max(0, (diameter - lineWidth / 2) / 2))
    }
}

enum FireTimerTiming {
    static func share(_ remaining: Double, timeout: Double) -> CGFloat {
        max(0, min(0.99, CGFloat(remaining / timeout)))
    }

    static func angle(_ share: CGFloat) -> CGFloat {
        -.pi / 2 + 2 * .pi * (1 - share)
    }

    static func longitude(_ angle: CGFloat) -> CGFloat {
        angle - .pi / 2 + .pi / 6
    }
}

struct FireTimerCountdown: Equatable {
    private var pauseStart: Double?
    private var pausedTotal = 0.0

    mutating func retime(paused: Bool, at now: Double) {
        pausedTotal = 0
        pauseStart = paused ? now : nil
    }

    mutating func setPaused(_ paused: Bool, at now: Double) {
        if paused {
            pauseStart = now
        } else if let start = pauseStart {
            pausedTotal += now - start
            pauseStart = nil
        }
    }

    func remaining(deadline: Double, timeout: Double, at now: Double) -> Double {
        guard deadline.isFinite else { return timeout }
        let held = pausedTotal + (pauseStart.map { now - $0 } ?? 0)
        return min(timeout, max(0, deadline - now + held))
    }
}

enum FireTimerPace {
    static func delay(remaining: Double, timeout: Double, radius: Double, scale: Double, wall: Double, colorCount: Int, perSecondStep: Double) -> Double? {
        guard remaining > 0 else { return nil }
        let pixelsPerSecond = 2 * Double.pi * radius * scale / timeout
        let hold = remaining - 0.99 * timeout
        var delay = hold > 0 ? hold : pixelsPerSecond > 0 ? 0.5 / pixelsPerSecond : remaining
        let steps = perSecondStep * 255
        if colorCount > 1, steps > 0 {
            let perStep = timeout / steps
            delay = min(delay, perStep <= 1 ? wall.rounded(.down) + 1.001 - wall : perStep)
        }
        return max(1.0 / 120, min(delay, remaining))
    }
}

enum FireTimerWake {
    static func due(now: Double, deadline: Double, timeout: Double, remaining: Double, hasEvents: Bool, halfSent: Bool, timeoutSent: Bool, paused: Bool) -> Double? {
        guard hasEvents else { return nil }
        var due = Double.infinity
        if !halfSent { due = min(due, deadline - timeout / 2) }
        if !timeoutSent, !paused { due = min(due, now + remaining) }
        return due.isFinite ? due : nil
    }

    static func events(now: Double, deadline: Double, timeout: Double, remaining: Double, hasEvents: Bool, halfSent: Bool, timeoutSent: Bool, paused: Bool) -> (half: Bool, timeout: Bool) {
        guard hasEvents else { return (false, false) }
        return (!halfSent && now >= deadline - timeout / 2 - 0.001, !timeoutSent && !paused && remaining <= 0.001)
    }
}
