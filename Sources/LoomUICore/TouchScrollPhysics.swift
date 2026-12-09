import Foundation

package struct LoomTouchFlight {
    private static let scrollDuration: TimeInterval = 0.3
    package static let openEdgeDistance: CGFloat = 10_000_000

    package struct Sample {
        package let time: TimeInterval
        package let offset: CGFloat
        package let velocity: CGFloat

        package init(time: TimeInterval, offset: CGFloat, velocity: CGFloat) {
            self.time = time
            self.offset = offset
            self.velocity = velocity
        }
    }

    package let samples: [Sample]
    package let rate: CGFloat
    package let vScale: CGFloat
    package let bounceTime: TimeInterval?
    package let target: CGFloat?
    package let scrollStart: TimeInterval?

    package init(at time: TimeInterval, from offset: CGFloat, velocity: CGFloat, rate: CGFloat, vScale: CGFloat,
         maxY: CGFloat, bounceTop: Bool, bounceBottom: Bool, frames: LoomGlideFrames, target: CGFloat? = nil,
         scrollStart: TimeInterval? = nil, minOpen: Bool = false, maxOpen: Bool = false, minY: CGFloat = 0,
         scale: CGFloat = 1) {
        self.rate = rate
        self.vScale = vScale
        self.target = target
        self.scrollStart = scrollStart
        let low = minOpen ? offset - Self.openEdgeDistance : minY
        let high = maxOpen ? offset + Self.openEdgeDistance : maxY
        let origin = offset < low && !bounceTop ? low : offset > high && !bounceBottom ? high : offset
        let distance = target.map { $0 - origin }
        let seed = distance.map {
            $0 == 0 ? 0 : copysign(abs($0) * (1 - rate) / (rate * vScale) + LoomTouchDeceleration.velocityFloor, $0)
        } ?? velocity
        var points = [Sample(time: time, offset: origin, velocity: seed)]
        var edge: TimeInterval?
        var nextIndex = floor((time - frames.phase) / frames.period) + 1
        var tick = time
        if let target, let scrollStart {
            points = Self.scrollSamples(at: time, from: origin, to: target, startingAt: scrollStart, frames: frames, firstFrame: nextIndex)
        } else if let target, let distance, distance != 0 {
            let duration = log(LoomTouchDeceleration.velocityFloor / abs(seed)) / log(rate) / 1000
            let finish = time + duration
            while true {
                tick = frames.frame(nextIndex)
                guard tick < finish else { break }
                let decay = pow(rate, (tick - time) * 1000)
                let delta = seed * rate * (1 - decay) / (1 - rate) * vScale
                points.append(Sample(time: tick, offset: origin + delta, velocity: seed * decay))
                nextIndex += 1
            }
            points.append(Sample(time: finish, offset: target, velocity: 0))
        } else if target == nil && (abs(seed) >= LoomTouchDeceleration.velocityFloor || offset < low || offset > high) {
            var decay = LoomTouchDeceleration(offset: origin, velocity: seed, min: low, max: high, rate: rate, vScale: vScale,
                                              bounceTop: bounceTop && !minOpen, bounceBottom: bounceBottom && !maxOpen)
            if origin < low || origin > high { edge = time }
            while true {
                let next = frames.frame(nextIndex)
                let result = decay.step(dtMs: (frames.releaseRelative ? frames.period : next - tick) * 1000)
                if result.endedDeceleration && !result.settled {
                    if edge == nil { edge = frames.releaseRelative ? next : tick }
                    if frames.releaseRelative { decay.vScale = 1 }
                }
                let arrival = decay.stopArrival.map { tick + $0.timeMs / 1000 } ?? next
                let rounded = frames.releaseRelative && decay.offset != low && decay.offset != high
                let offset = rounded ? (decay.offset * scale).rounded(.toNearestOrEven) / scale : decay.offset
                points.append(Sample(time: arrival, offset: offset, velocity: result.settled ? 0 : decay.velocity))
                if result.settled { break }
                tick = next
                nextIndex += 1
            }
        }
        samples = points
        bounceTime = edge
    }

    private static func scrollSamples(at time: TimeInterval, from offset: CGFloat, to target: CGFloat,
                                      startingAt start: TimeInterval, frames: LoomGlideFrames, firstFrame: Double) -> [Sample] {
        let finish = start + scrollDuration
        let initialProgress = scrollProgress(at: time, from: start)
        guard offset != target, time < finish, initialProgress < 1 else {
            return [Sample(time: time, offset: target, velocity: 0)]
        }
        let distance = (target - offset) / (1 - initialProgress)
        func sample(_ t: TimeInterval) -> Sample {
            let progress = scrollProgress(at: t, from: start)
            let phase = (t - start) / scrollDuration
            let velocity = distance * sin(.pi * phase) * .pi / (2 * scrollDuration * 1000)
            return Sample(time: t, offset: offset + distance * (progress - initialProgress), velocity: velocity)
        }
        var points = [sample(time)]
        var next = firstFrame
        while frames.frame(next) < finish {
            points.append(sample(frames.frame(next)))
            next += 1
        }
        points.append(Sample(time: finish, offset: target, velocity: 0))
        return points
    }

    private static func scrollProgress(at time: TimeInterval, from start: TimeInterval) -> CGFloat {
        let phase = min(max((time - start) / scrollDuration, 0), 1)
        let wave = sin(.pi * phase / 2)
        return wave * wave
    }

    private init(continuing flight: LoomTouchFlight, samples: [Sample], translatedBy shift: CGFloat) {
        self.samples = samples
        rate = flight.rate
        vScale = flight.vScale
        bounceTime = nil
        target = flight.target.map { $0 + shift }
        scrollStart = flight.scrollStart
    }

    package func translatedRemaining(by shift: CGFloat, at time: TimeInterval, maxY: CGFloat,
                             minOpen: Bool = false, maxOpen: Bool = false, minY: CGFloat = 0) -> LoomTouchFlight? {
        guard bounceTime == nil, time >= first.time, time < last.time else { return nil }
        func translated(_ point: Sample) -> Sample {
            Sample(time: point.time, offset: point.offset + shift, velocity: point.velocity)
        }
        var remaining = [translated(sample(at: time))]
        remaining.append(contentsOf: samples.lazy.drop(while: { $0.time <= time }).map(translated))
        guard remaining.allSatisfy({ (minOpen || $0.offset >= minY) && (maxOpen || $0.offset <= maxY) }) else { return nil }
        return LoomTouchFlight(continuing: self, samples: remaining, translatedBy: shift)
    }

    package var first: Sample { samples[0] }
    package var last: Sample { samples[samples.count - 1] }

    package func sample(at time: TimeInterval) -> Sample {
        if time >= last.time { return last }
        if time <= first.time { return first }
        var lo = 0
        var hi = samples.count - 1
        while hi - lo > 1 {
            let middle = lo + (hi - lo) / 2
            if samples[middle].time <= time { lo = middle } else { hi = middle }
        }
        let start = samples[lo]
        let end = samples[hi]
        let fraction = (time - start.time) / (end.time - start.time)
        return Sample(time: time, offset: start.offset + (end.offset - start.offset) * fraction,
                      velocity: start.velocity + (end.velocity - start.velocity) * fraction)
    }
}

package struct LoomTouchDeceleration {
    package var offset: CGFloat
    package var velocity: CGFloat
    package let min: CGFloat
    package let max: CGFloat
    package let rate: CGFloat
    package var vScale: CGFloat
    package var bounceTop = true
    package var bounceBottom = true
    package var stopArrival: (timeMs: CGFloat, velocity: CGFloat)? = nil

    package static let velocityFloor: CGFloat = 0.01
    private static let settleTolerance: CGFloat = 0.5
    private static let bounceLnRate: CGFloat = -0.01005033585350145

    package static func decay(dtMs: CGFloat, rate: CGFloat) -> CGFloat { pow(rate, dtMs) }

    package mutating func step(dtMs: CGFloat) -> (settled: Bool, endedDeceleration: Bool) {
        guard dtMs > 0 else { let s = settleIfNeeded(); return (s, s) }
        let hi = Swift.max(max, min)
        let lo = min

        if offset >= lo, offset <= hi {
            guard velocity != 0 else { let s = settleIfNeeded(); return (s, s) }
            let decay = Self.decay(dtMs: dtMs, rate: rate)
            let dx = velocity * rate * (1 - decay) / (1 - rate) * vScale
            let proposed = offset + dx
            if proposed >= lo, proposed <= hi {
                offset = proposed
                velocity *= decay
                let s = settleIfNeeded()
                return (s, s)
            }
            let edge = proposed > hi ? hi : lo
            let frac = (edge - offset) / (proposed - offset)
            let timeToBound = dtMs * frac
            let decayE = Self.decay(dtMs: timeToBound, rate: rate)
            offset += velocity * rate * (1 - decayE) / (1 - rate) * vScale
            velocity *= decayE
            if !(proposed > hi ? bounceBottom : bounceTop) {
                stopArrival = (timeToBound, velocity * vScale)
                offset = edge
                velocity = 0
                return (true, true)
            }
            spring(dtMs: dtMs - timeToBound, toward: edge)
            return (settleIfNeeded(), true)
        } else {
            let aboveTop = offset < min
            let edge = aboveTop ? min : hi
            guard aboveTop ? bounceTop : bounceBottom else {
                offset = edge
                velocity = 0
                stopArrival = (0, 0)
                return (true, true)
            }
            spring(dtMs: dtMs, toward: edge)
            return (settleIfNeeded(), true)
        }
    }

    private mutating func spring(dtMs: CGFloat, toward edge: CGFloat) {
        guard dtMs > 0 else { return }
        let springK = exp(Self.bounceLnRate * dtMs)
        let decayRem = Self.decay(dtMs: dtMs, rate: rate)
        offset = edge + springK * (offset - edge)
        offset += velocity * rate * springK * (1 - decayRem) / (1 - rate)
        velocity *= decayRem * springK
    }

    private mutating func settleIfNeeded() -> Bool {
        guard settled() else { return false }
        offset = Swift.min(Swift.max(offset, min), Swift.max(max, min))
        return true
    }

    private func settled() -> Bool {
        let hi = Swift.max(max, min)
        let slow = abs(velocity) < Self.velocityFloor
        if offset >= min, offset <= hi { return slow }
        let nearEdge = abs(offset - min) <= Self.settleTolerance
            || abs(offset - hi) <= Self.settleTolerance
        return slow && nearEdge
    }
}
