import Foundation

package struct LoomGlideFrames: Equatable {
    package static let fallbackPeriod: TimeInterval = 1.0 / 60

    package let phase: TimeInterval
    package let period: TimeInterval
    package let interpolates: Bool
    package let releaseRelative: Bool

    package init(phase: TimeInterval, period: TimeInterval, interpolates: Bool = false, releaseRelative: Bool = false) {
        self.phase = phase
        self.period = period.isFinite && period > 0 ? period : Self.fallbackPeriod
        self.interpolates = interpolates
        self.releaseRelative = releaseRelative
    }

    package func frame(_ index: Double) -> TimeInterval {
        phase + index * period
    }

    package func nearestIndex(to t: TimeInterval) -> Double {
        ((t - phase) / period).rounded()
    }
}

package struct LoomGlidePlan {
    package static let unboundedEdge: CGFloat = 1e8
    package static let hold: TimeInterval = 1.0 / 240
    package static let replayFramePeriod: TimeInterval = 1.0 / 120

    package let anchorTime: TimeInterval
    package let maxY: CGFloat
    package let clipHeight: CGFloat
    package let bounceTop: Bool
    package let bounceBottom: Bool
    package let scale: CGFloat
    package let frames: LoomGlideFrames
    package let momentum: LoomScrollMomentum
    package let finish: TimeInterval
    package let rest: CGFloat
    package let bounceTime: TimeInterval?
    private let lower: Double?
    private let upper: Double?

    package init(at time: TimeInterval, from anchor: CGFloat, velocity v: CGFloat, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames? = nil) {
        let scale = max(1, scale)
        let geometry = Self.geometry(maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let momentum = LoomScrollMomentum(
            initialOrigin: Double(anchor),
            velocity: Double(v),
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: Double(1 / scale),
            roundsToPoints: true
        )
        self.init(at: time, momentum: momentum, maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                  frames: frames ?? LoomGlideFrames(phase: time, period: Self.replayFramePeriod))
    }

    private init(at time: TimeInterval, momentum: LoomScrollMomentum, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames) {
        anchorTime = time
        self.maxY = maxY
        self.clipHeight = clipHeight
        self.bounceTop = bounceTop
        self.bounceBottom = bounceBottom
        self.scale = scale
        self.frames = frames
        self.momentum = momentum
        let high = Double(max(0, maxY))
        lower = bounceTop ? nil : 0
        upper = bounceBottom ? nil : high
        var duration = momentum.durationUntilStop
        if let hit = Self.stiffEdgeHit(momentum, lower: lower, upper: upper) { duration = min(duration, hit) }
        finish = time + duration
        let edge = min(max(momentum.destinationOrigin, lower ?? -.infinity), upper ?? .infinity)
        rest = min(max(CGFloat(edge), 0), CGFloat(high))
        bounceTime = momentum.durationUntilRubberBand >= 0 ? time + momentum.durationUntilRubberBand : nil
    }

    private static func geometry(maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomGlidePlan.unboundedEdge)
        let high = Double(max(0, maxY))
        return ScrollRubberBandModel.Geometry(
            minimumOffset: bounceTop ? 0 : -far,
            maximumOffset: bounceBottom ? high : high + far,
            clipHeight: Double(clipHeight)
        )
    }

    private static func stiffEdgeHit(_ momentum: LoomScrollMomentum, lower: Double?, upper: Double?) -> Double? {
        let origin = momentum.initialOrigin
        let destination = momentum.destinationOrigin
        let edge: Double
        if let upper, destination > upper {
            edge = upper
        } else if let lower, destination < lower {
            edge = lower
        } else {
            return nil
        }
        let direction: Double = destination >= origin ? 1 : -1
        let distance = (edge - origin) * direction
        guard distance > 0 else { return 0 }
        let displacement = momentum.freeFlightDisplacement
        guard displacement > distance else { return momentum.freeFlightDuration }
        let remaining = (displacement - max(distance - 0.5, 0)) / momentum.momentumConstant
        return momentum.freeFlightDuration - pow(remaining, 0.25)
    }

    package var anchor: CGFloat { CGFloat(momentum.initialOrigin) }

    package func translated(by moved: CGFloat, maxY newMaxY: CGFloat) -> LoomGlidePlan {
        let geometry = Self.geometry(maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom)
        let resynchronized = LoomScrollMomentum(
            initialOrigin: momentum.initialOrigin + Double(moved),
            velocity: momentum.initialVelocity,
            documentHeight: geometry.documentHeight,
            clipHeight: geometry.clipHeight,
            constrainedMinOrigin: geometry.constrainedClipOriginY,
            documentOrigin: geometry.documentOriginY,
            tolerance: momentum.tolerance,
            decelerationRate: momentum.decelerationRate,
            roundsToPoints: momentum.roundsToPoints
        )
        return LoomGlidePlan(at: anchorTime, momentum: resynchronized, maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames)
    }

    package func isBouncing(at t: TimeInterval) -> Bool {
        guard let bounceTime else { return false }
        return t >= bounceTime
    }

    package func speed(at t: TimeInterval) -> CGFloat {
        guard t < finish else { return 0 }
        return CGFloat(abs(momentum.speed(at: max(0, t - anchorTime))))
    }

    package func offset(at t: TimeInterval) -> CGFloat {
        if t >= finish { return rest }
        var position = momentum.position(at: max(0, t - anchorTime))
        if let lower, position < lower { position = lower }
        if let upper, position > upper { position = upper }
        return CGFloat(position)
    }

    package func samples(from start: TimeInterval, until limit: TimeInterval? = nil) -> (times: [TimeInterval], offsets: [CGFloat]) {
        let done = max(min(finish, limit ?? finish), start)
        let half = frames.period / 2
        var index = frames.nearestIndex(to: start)
        var value = offset(at: frames.frame(index))
        var times: [TimeInterval] = [start]
        var offsets: [CGFloat] = [value]
        while true {
            index += 1
            let frame = frames.frame(index)
            let key = frame - half
            guard key < done else { break }
            let y = offset(at: frame)
            guard y != value else { continue }
            value = y
            if key <= start {
                offsets[0] = y
                continue
            }
            times.append(key)
            offsets.append(y)
        }
        times.append(done)
        offsets.append(done >= finish ? rest : offset(at: frames.frame(frames.nearestIndex(to: done))))
        return (times, offsets)
    }
}

package struct LoomTrackingBlend {
    package let from: CGFloat
    package let begin: TimeInterval
    package let duration: TimeInterval

    package init(from: CGFloat, begin: TimeInterval, duration: TimeInterval) {
        self.from = from
        self.begin = begin
        self.duration = duration
    }

    package var end: TimeInterval { begin + duration }

    package func remaining(at t: TimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return from * CGFloat(1 - min(max((t - begin) / duration, 0), 1))
    }
}

package struct LoomGlideTrack {
    package var times: [TimeInterval]
    package var offsets: [CGFloat]
    package var position: CGFloat
    package var translation: CGFloat = 0

    package init(times: [TimeInterval], offsets: [CGFloat], position: CGFloat) {
        self.times = times
        self.offsets = offsets
        self.position = position
    }

    package func offset(at t: TimeInterval) -> CGFloat {
        guard let first = times.first, let last = offsets.last else { return -position }
        if t < first { return offsets[0] + translation }
        if t >= times[times.count - 1] { return last + translation }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        return translation + offsets[lo]
    }

    package func residualPositionY(at t: TimeInterval, lead: CGFloat) -> CGFloat {
        lead - offset(at: t) - position
    }
}
