import LoomPlatform
import LoomCore

extension LoomLayerScrolling {
    static let logsMomentum = ProcessInfo.processInfo.environment["LOOM_MOMENTUM_LOG"] == "1"
    static let glideKey = ScrollLayer.residualPrefix + "glide"
    static let glidePinKey = ScrollLayer.pinPrefix + ScrollLayer.residualPrefix + "glide.pin"
    public static var glideLookahead: CGFloat = 0.25
    static var projectionInterval: CFTimeInterval { max(1.0 / 60, glideLookahead.isFinite ? glideLookahead : 0.25) }
    static let glideRampStart: Double = 0.1
    static let glideRampStep: Double = 0.1
    static let trackingBlendKey = "loom.tracking.blend"
}

struct LoomGlideFrames: Equatable {
    static let fallbackPeriod: CFTimeInterval = 1.0 / 60

    let phase: CFTimeInterval
    let period: CFTimeInterval
    let interpolates: Bool
    let releaseRelative: Bool

    init(phase: CFTimeInterval, period: CFTimeInterval, interpolates: Bool = false, releaseRelative: Bool = false) {
        self.phase = phase
        self.period = period.isFinite && period > 0 ? period : Self.fallbackPeriod
        self.interpolates = interpolates
        self.releaseRelative = releaseRelative
    }

    func frame(_ index: Double) -> CFTimeInterval {
        phase + index * period
    }

    func nearestIndex(to t: CFTimeInterval) -> Double {
        ((t - phase) / period).rounded()
    }
}

struct LoomGlidePlan {
    static let hold: CFTimeInterval = 1.0 / 240
    static let replayFramePeriod: CFTimeInterval = 1.0 / 120

    let anchorTime: CFTimeInterval
    private(set) var maxY: CGFloat
    private(set) var minY: CGFloat
    let clipHeight: CGFloat
    let bounceTop: Bool
    let bounceBottom: Bool
    let minOpen: Bool
    let maxOpen: Bool
    let scale: CGFloat
    let frames: LoomGlideFrames
    let momentum: LoomScrollMomentum?
    let touchFlight: LoomTouchFlight?
    let finish: CFTimeInterval
    let rest: CGFloat
    let bounceTime: CFTimeInterval?
    private var lower: Double?
    private var upper: Double?
    private let requestedRest: CGFloat?

    init(at time: CFTimeInterval, from anchor: CGFloat, velocity v: CGFloat, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames? = nil,
         minOpen: Bool = false, maxOpen: Bool = false, minY: CGFloat = 0) {
        let scale = max(1, scale)
        let geometry = Self.geometry(maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                                     anchor: anchor, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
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
                  frames: frames ?? LoomGlideFrames(phase: time, period: Self.replayFramePeriod), minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    private init(at time: CFTimeInterval, momentum initialMomentum: LoomScrollMomentum, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat, frames: LoomGlideFrames, requestedRest: CGFloat? = nil,
                 minOpen: Bool = false, maxOpen: Bool = false, minY: CGFloat = 0) {
        anchorTime = time
        self.maxY = maxY
        self.minY = minY
        self.clipHeight = clipHeight
        self.bounceTop = bounceTop
        self.bounceBottom = bounceBottom
        self.minOpen = minOpen
        self.maxOpen = maxOpen
        self.scale = scale
        self.frames = frames
        self.requestedRest = requestedRest
        let momentum = requestedRest.map { initialMomentum.settling(at: Double(min(max(minOpen ? -.infinity : minY, $0), maxOpen ? .infinity : maxY))) } ?? initialMomentum
        self.momentum = momentum
        touchFlight = nil
        let high = Double(max(0, maxY))
        lower = minOpen || bounceTop ? nil : Double(minY)
        upper = maxOpen || bounceBottom ? nil : high
        var duration = momentum.durationUntilStop
        if let hit = Self.stiffEdgeHit(momentum, lower: lower, upper: upper) { duration = min(duration, hit) }
        finish = time + duration
        let edge = min(max(momentum.destinationOrigin, lower ?? -.infinity), upper ?? .infinity)
        rest = min(max(CGFloat(edge), minOpen ? -.infinity : minY), maxOpen ? .infinity : CGFloat(high))
        bounceTime = momentum.durationUntilRubberBand >= 0 ? time + momentum.durationUntilRubberBand : nil
    }

    init(at time: CFTimeInterval, from offset: CGFloat, touchVelocity: CGFloat, rate: CGFloat, vScale: CGFloat,
         maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool, scale: CGFloat,
         frames: LoomGlideFrames, target: CGFloat? = nil, scrollStart: TimeInterval? = nil,
         minOpen: Bool = false, maxOpen: Bool = false, minY: CGFloat = 0) {
        let frames = frames.releaseRelative && frames.phase != time
            ? LoomGlideFrames(phase: time, period: frames.period, interpolates: frames.interpolates, releaseRelative: true)
            : frames
        let flight = LoomTouchFlight(at: time, from: offset, velocity: touchVelocity, rate: rate, vScale: vScale,
                                     maxY: maxY, bounceTop: bounceTop, bounceBottom: bounceBottom, frames: frames,
                                     target: target.map { min(max(minOpen ? -.infinity : minY, $0), maxOpen ? .infinity : maxY) },
                                     scrollStart: scrollStart, minOpen: minOpen, maxOpen: maxOpen, minY: minY, scale: scale)
        self.init(flight: flight, maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                  scale: scale, frames: frames, requestedRest: target, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    private init(flight: LoomTouchFlight, maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool,
                 scale: CGFloat, frames: LoomGlideFrames, requestedRest: CGFloat?,
                 minOpen: Bool, maxOpen: Bool, minY: CGFloat) {
        anchorTime = flight.first.time
        self.maxY = maxY
        self.minY = minY
        self.clipHeight = clipHeight
        self.bounceTop = bounceTop
        self.bounceBottom = bounceBottom
        self.minOpen = minOpen
        self.maxOpen = maxOpen
        self.scale = scale
        self.frames = frames
        self.requestedRest = requestedRest
        momentum = nil
        lower = nil
        upper = nil
        touchFlight = flight
        finish = flight.last.time
        rest = flight.last.offset
        bounceTime = flight.bounceTime
    }

    private static func geometry(maxY: CGFloat, clipHeight: CGFloat, bounceTop: Bool, bounceBottom: Bool,
                                 anchor: CGFloat, minOpen: Bool, maxOpen: Bool, minY: CGFloat) -> ScrollRubberBandModel.Geometry {
        let far = Double(LoomLayerScrolling.unboundedEdge)
        let high = Double(max(0, maxY))
        return ScrollRubberBandModel.Geometry(
            minimumOffset: minOpen ? Double(anchor - LoomTouchFlight.openEdgeDistance) : bounceTop ? Double(minY) : Double(minY) - far,
            maximumOffset: maxOpen ? Double(anchor + LoomTouchFlight.openEdgeDistance) : bounceBottom ? high : high + far,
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

    var anchor: CGFloat { touchFlight?.first.offset ?? CGFloat(momentum?.initialOrigin ?? 0) }

    var initialVelocity: CGFloat { touchFlight.map { $0.first.velocity * 1000 } ?? CGFloat(momentum?.initialVelocity ?? 0) }

    func settling(at target: CGFloat, animatedTouchScroll: Bool = false) -> LoomGlidePlan {
        let target = min(max(minOpen ? -.infinity : minY, target), maxOpen ? .infinity : maxY)
        if let flight = touchFlight {
            guard animatedTouchScroll || target != rest else { return self }
            return LoomGlidePlan(at: anchorTime, from: anchor, touchVelocity: flight.first.velocity, rate: flight.rate, vScale: flight.vScale,
                                 maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                                 frames: frames, target: target, scrollStart: animatedTouchScroll ? anchorTime : nil, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        }
        guard target != rest, let momentum else { return self }
        return LoomGlidePlan(at: anchorTime, momentum: momentum, maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames, requestedRest: target, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    func translated(by moved: CGFloat, maxY newMaxY: CGFloat, at time: CFTimeInterval? = nil) -> LoomGlidePlan {
        if let flight = touchFlight {
            let time = time ?? CACurrentMediaTime()
            let bouncing = isBouncing(at: time)
            let shiftedTarget = requestedRest.map { $0 + moved }
            let clipsScrollTarget = flight.scrollStart != nil && shiftedTarget.map { !minOpen && $0 < minY || !maxOpen && $0 > newMaxY } == true
            let rebuild = bouncing || newMaxY != maxY || clipsScrollTarget
            let sample = rebuild ? flight.sample(at: time) : flight.first
            return LoomGlidePlan(at: rebuild ? time : anchorTime, from: sample.offset + moved, touchVelocity: sample.velocity,
                                 rate: flight.rate, vScale: bouncing ? 1 : flight.vScale,
                                 maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                                 frames: frames, target: shiftedTarget, scrollStart: flight.scrollStart, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        }
        guard let momentum else { return self }
        let geometry = Self.geometry(maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                                     anchor: anchor + moved, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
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
        return LoomGlidePlan(at: anchorTime, momentum: resynchronized, maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames, requestedRest: requestedRest, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    func rebasingSteppedFlight(by moved: CGFloat, maxY newMaxY: CGFloat, at time: CFTimeInterval) -> LoomGlidePlan {
        guard let flight = touchFlight?.translatedRemaining(by: moved, at: time, maxY: newMaxY, minOpen: minOpen, maxOpen: maxOpen, minY: minY) else {
            return translated(by: moved, maxY: newMaxY, at: time)
        }
        return LoomGlidePlan(flight: flight, maxY: newMaxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                             scale: scale, frames: frames, requestedRest: requestedRest.map { $0 + moved }, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    func replacingTouchEdges(at time: CFTimeInterval, top: Bool, bottom: Bool) -> LoomGlidePlan? {
        guard let flight = touchFlight, top != bounceTop || bottom != bounceBottom else { return nil }
        let sample = flight.sample(at: time)
        let stopped = (!minOpen && !top && sample.offset < minY) || (!maxOpen && !bottom && sample.offset > maxY)
        return LoomGlidePlan(at: time, from: sample.offset, touchVelocity: stopped ? 0 : sample.velocity,
                             rate: flight.rate, vScale: flight.vScale, maxY: maxY, clipHeight: clipHeight,
                             bounceTop: top, bounceBottom: bottom, scale: scale, frames: frames, target: requestedRest,
                             scrollStart: flight.scrollStart, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    func declaringEdges(at time: CFTimeInterval, minOpen: Bool, maxOpen: Bool,
                        bounceTop: Bool, bounceBottom: Bool, minY: CGFloat, maxY: CGFloat) -> LoomGlidePlan {
        if let flight = touchFlight {
            let sample = flight.sample(at: time)
            return LoomGlidePlan(at: time, from: sample.offset, touchVelocity: sample.velocity,
                                 rate: flight.rate, vScale: flight.vScale, maxY: maxY, clipHeight: clipHeight,
                                 bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale, frames: frames,
                                 target: requestedRest, scrollStart: flight.scrollStart, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        }
        return LoomGlidePlan(at: time, from: offset(at: time), velocity: speed(at: time) * (rest < anchor ? -1 : 1),
                             maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                             scale: scale, frames: frames, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
    }

    func replacingBounds(at time: CFTimeInterval, from offset: CGFloat, minY: CGFloat, maxY: CGFloat, moved: CGFloat) -> LoomGlidePlan {
        if let flight = touchFlight {
            return LoomGlidePlan(at: time, from: offset, touchVelocity: flight.sample(at: time).velocity,
                                 rate: flight.rate, vScale: isBouncing(at: time) ? 1 : flight.vScale,
                                 maxY: maxY, clipHeight: clipHeight, bounceTop: bounceTop, bounceBottom: bounceBottom,
                                 scale: scale, frames: frames, target: requestedRest.map { $0 + moved },
                                 scrollStart: flight.scrollStart, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        }
        let elapsed = max(0, time - anchorTime)
        let velocity: CGFloat
        if let momentum, isBouncing(at: time) {
            velocity = (momentum.calculatedPosition(at: elapsed + 0.001) - momentum.calculatedPosition(at: elapsed)) * 1000
        } else {
            velocity = momentum?.velocity(at: elapsed) ?? 0
        }
        let plan = LoomGlidePlan(at: time, from: offset, velocity: velocity, maxY: maxY, clipHeight: clipHeight,
                                 bounceTop: bounceTop, bounceBottom: bounceBottom, scale: scale,
                                 frames: frames, minOpen: minOpen, maxOpen: maxOpen, minY: minY)
        return requestedRest.map { plan.settling(at: $0 + moved) } ?? plan
    }

    func reachesEdge(top: Bool, between old: CGFloat, and new: CGFloat, at time: CFTimeInterval) -> Bool {
        let limit = top ? max(old, new) + 0.5 : min(old, new) - 0.5
        func reaches(_ offset: CGFloat) -> Bool { top ? offset <= limit : offset >= limit }
        if reaches(rest) || reaches(offset(at: time)) { return true }
        return touchFlight?.samples.contains { $0.time >= time && reaches($0.offset) } == true
    }

    func updatingUnusedBounds(minY: CGFloat, maxY: CGFloat) -> LoomGlidePlan {
        var plan = self
        plan.minY = minY
        plan.maxY = maxY
        if lower != nil { plan.lower = Double(minY) }
        if upper != nil { plan.upper = Double(maxY) }
        return plan
    }

    func edgeArrival(publishedAt start: CFTimeInterval, from offset: CGFloat,
                     bakedTimes: [CFTimeInterval], bakedOffsets: [CGFloat]) -> LoomGlideEdgeArrival? {
        guard bounceTime != nil, offset != rest else { return nil }
        let direction: CGFloat = rest > offset ? 1 : -1
        if let flight = touchFlight {
            guard let sample = flight.samples.first(where: { $0.time >= start && ($0.offset - rest) * direction > 0.5 }) else { return nil }
            return LoomGlideEdgeArrival(time: sample.time - start, velocity: sample.velocity * 1000)
        }
        guard let momentum, let index = bakedOffsets.firstIndex(where: { ($0 - rest) * direction > 0.5 }) else { return nil }
        let time = bakedTimes[index]
        let sampleTime = frames.frame(frames.nearestIndex(to: time + frames.period / 2))
        return LoomGlideEdgeArrival(time: time - start, velocity: CGFloat(momentum.velocity(at: max(0, sampleTime - anchorTime))))
    }

    func isBouncing(at t: CFTimeInterval) -> Bool {
        guard let bounceTime else { return false }
        return t >= bounceTime
    }

    func speed(at t: CFTimeInterval) -> CGFloat {
        guard t < finish else { return 0 }
        if let flight = touchFlight {
            return abs(flight.sample(at: t).velocity) * 1000 * (isBouncing(at: t) ? 1 : flight.vScale)
        }
        return CGFloat(abs(momentum?.speed(at: max(0, t - anchorTime)) ?? 0))
    }

    func offset(at t: CFTimeInterval) -> CGFloat {
        if t >= finish { return rest }
        if let flight = touchFlight { return flight.sample(at: t).offset }
        guard let momentum else { return rest }
        var position = momentum.position(at: max(0, t - anchorTime))
        if let lower, position < lower { position = lower }
        if let upper, position > upper { position = upper }
        return CGFloat(position)
    }

    func samples(from start: CFTimeInterval, until limit: CFTimeInterval? = nil) -> (times: [CFTimeInterval], offsets: [CGFloat]) {
        let done = max(min(finish, limit ?? finish), start)
        if frames.interpolates {
            var times = [start]
            var offsets = [offset(at: start)]
            var index = ((start - frames.phase) / frames.period).rounded(.down) + 1
            while frames.frame(index) < done {
                let time = frames.frame(index)
                if time > start {
                    times.append(time)
                    offsets.append(offset(at: time))
                }
                index += 1
            }
            if done > start {
                times.append(done)
                offsets.append(offset(at: done))
            }
            return (times, offsets)
        }
        let half = frames.period / 2
        var index = frames.nearestIndex(to: start)
        var value = offset(at: frames.frame(index))
        var times: [CFTimeInterval] = [start]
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

final class LoomGlidePlanPublication {
    let id: UInt64
    let kind: LoomGlidePlanReport.Kind
    let plan: LoomGlidePlan?
    let start: CFTimeInterval
    let offset: CGFloat
    let content: CALayer
    private let localStart: CFTimeInterval
    private let localRate: CFTimeInterval
    private let brakeSamples: (times: [TimeInterval], offsets: [CGFloat])?

    init(id: UInt64, kind: LoomGlidePlanReport.Kind, plan: LoomGlidePlan?, start: TimeInterval, offset: CGFloat,
         content: CALayer, brakeSamples: (times: [TimeInterval], offsets: [CGFloat])?) {
        self.id = id
        self.kind = kind
        self.plan = plan
        self.start = start
        self.offset = offset
        self.content = content
        self.brakeSamples = brakeSamples
        localStart = content.convertTime(start, from: nil)
        localRate = content.convertTime(start + 1, from: nil) - localStart
    }

    private lazy var samples: (times: [TimeInterval], offsets: [CGFloat], arrival: LoomGlideEdgeArrival?) = {
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan.publish", count: plan?.touchFlight?.samples.count ?? 0)
        #endif
        var samples = plan?.samples(from: start) ?? (times: [start], offsets: [offset])
        #if DEBUG
        defer { signpost?.end(count: samples.times.count) }
        #endif
        samples.offsets[0] = offset
        let arrival = plan?.edgeArrival(publishedAt: start, from: offset, bakedTimes: samples.times, bakedOffsets: samples.offsets)
        return (samples.times, samples.offsets, arrival)
    }()

    lazy var report: LoomGlidePlanReport = {
        let arrival = samples.arrival.map { LoomGlideEdgeArrival(time: start + $0.time, velocity: $0.velocity) }
        return LoomGlidePlanReport(id: id, kind: kind, times: brakeSamples?.times ?? samples.times,
                                   offsets: brakeSamples?.offsets ?? samples.offsets, edgeArrival: arrival)
    }()

    lazy var path = LoomGlidePlanPath(id: id, kind: .init(kind),
                                     times: samples.times.map { localStart + ($0 - start) * localRate },
                                     offsets: samples.offsets, content: content, edgeArrival: samples.arrival)
}

struct LoomTrackingBlend {
    let from: CGFloat
    let begin: CFTimeInterval
    let duration: CFTimeInterval

    var end: CFTimeInterval { begin + duration }

    func remaining(at t: CFTimeInterval) -> CGFloat {
        guard duration > 0 else { return 0 }
        return from * CGFloat(1 - min(max((t - begin) / duration, 0), 1))
    }
}

struct LoomGlideTrack {
    var times: [CFTimeInterval]
    var offsets: [CGFloat]
    var position: CGFloat
    var translation: CGFloat = 0
    var interpolates = false

    func offset(at t: CFTimeInterval) -> CGFloat {
        guard let first = times.first, let last = offsets.last else { return -position }
        if t < first { return offsets[0] + translation }
        if t >= times[times.count - 1] { return last + translation }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid } else { hi = mid }
        }
        if interpolates {
            let duration = times[hi] - times[lo]
            let fraction = duration > 0 ? (t - times[lo]) / duration : 0
            return translation + offsets[lo] + (offsets[hi] - offsets[lo]) * CGFloat(fraction)
        }
        return translation + offsets[lo]
    }

    func residualPositionY(at t: CFTimeInterval, lead: CGFloat) -> CGFloat {
        lead - offset(at: t) - position
    }
}

extension ScrollLayer {
    func issueGlide(_ track: LoomGlideTrack, maximumRate: Float? = nil) {
        guard let first = track.times.first, let last = track.times.last else { return }
        let span = max(last - first, 0) + LoomGlidePlan.hold
        let a = CAKeyframeAnimation(keyPath: "position")
        var values = track.offsets.map { NSValue(point: CGPoint(x: 0, y: -$0 - track.position)) }
        if track.interpolates, let final = values.last { values.append(final) }
        a.values = values
        a.keyTimes = track.times.map { NSNumber(value: ($0 - first) / span) } + [1]
        a.calculationMode = track.interpolates ? .linear : .discrete
        a.beginTime = first
        a.duration = span
        a.isAdditive = true
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            if let maximumRate {
                a.preferredFrameRateRange = LoomFrameClock.steadyRange(maximumRate)
            } else if !track.interpolates, let range = LoomFrameClock.fastRange(screenRate: Float(LoomFrameClock.mainScreenRate ?? 60), lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled) {
                a.preferredFrameRateRange = range
            }
        }
        dropTrackingBlend()
        let key = LoomLayerScrolling.glideKey
        content.add(a, forKey: key)
        if track.interpolates {
            installGlideMirror(a)
        } else {
            mirror?.add(a, forKey: key)
        }
        if !counterKeys.contains(key) {
            if counterKeys.count > 32 { counterKeys = counterKeys.filter { content.animation(forKey: $0) != nil } }
            counterKeys.insert(key)
        }
        glidePins = (content.sublayers ?? []).filter { $0.zPosition == 1 }
        for sub in glidePins { ScrollLayer.counter(a, key: key, on: sub) }
        glideTrack = track
        refreshAttachmentTracks()
        glideChanged?()
    }

    private func installGlideMirror(_ animation: CAAnimation) {
        guard let mirror, let copied = animation.copy() as? CAAnimation else { return }
        copied.beginTime = mirror.convertTime(content.convertTime(animation.beginTime, to: nil), from: nil)
        mirror.add(copied, forKey: LoomLayerScrolling.glideKey)
    }

    func replaceInterpolatedGlideMirror(_ old: CALayer?) {
        guard glideTrack?.interpolates == true, let animation = content.animation(forKey: LoomLayerScrolling.glideKey) else { return }
        old?.removeAnimation(forKey: LoomLayerScrolling.glideKey)
        installGlideMirror(animation)
    }

    func holdGlidePins(model: CGFloat, maximumRate: Float? = nil) {
        guard !glidePins.isEmpty else { return }
        let hold = -model - content.position.y
        let b = CABasicAnimation(keyPath: "position")
        b.fromValue = NSValue(point: CGPoint(x: 0, y: hold))
        b.toValue = NSValue(point: CGPoint(x: 0, y: hold))
        b.beginTime = 0
        b.duration = 3600
        b.isAdditive = true
        b.fillMode = .both
        b.isRemovedOnCompletion = false
        if #available(macOS 12.0, *), let maximumRate { b.preferredFrameRateRange = LoomFrameClock.steadyRange(maximumRate) }
        for sub in glidePins where sub.superlayer === content && sub.zPosition == 1 { sub.add(b, forKey: LoomLayerScrolling.glidePinKey) }
    }

    func blendTracking(by moved: CGFloat, from begin: CFTimeInterval, duration: CFTimeInterval) {
        let start = content.convertTime(begin, from: nil)
        let from = moved + (trackingBlend?.remaining(at: start) ?? 0)
        let a = CABasicAnimation(keyPath: "position")
        a.fromValue = NSValue(point: CGPoint(x: 0, y: from))
        a.toValue = NSValue(point: .zero)
        a.isAdditive = true
        a.beginTime = start
        a.duration = duration
        a.fillMode = .backwards
        let key = LoomLayerScrolling.trackingBlendKey
        content.add(a, forKey: key)
        mirror?.add(a, forKey: key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { ScrollLayer.counter(a, key: key, on: sub) }
        LoomGlideTrace.log("blend moved=\(LoomGlideTrace.f(moved)) from=\(LoomGlideTrace.f(from)) begin=\(String(format: "%.4f", start - LoomTraceClock.origin)) duration=\(String(format: "%.4f", duration)) now=\(String(format: "%.4f", CACurrentMediaTime() - LoomTraceClock.origin))")
        trackingBlend = LoomTrackingBlend(from: from, begin: start, duration: duration)
        refreshAttachmentTracks()
        glideChanged?()
    }

    func dropTrackingBlend() {
        guard trackingBlend != nil else { return }
        trackingBlend = nil
        let key = LoomLayerScrolling.trackingBlendKey
        content.removeAnimation(forKey: key)
        mirror?.removeAnimation(forKey: key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 { sub.removeAnimation(forKey: ScrollLayer.pinPrefix + key) }
        refreshAttachmentTracks()
    }

    func dropGlide() {
        guard glideTrack != nil else { return }
        glideTrack = nil
        glidePins = []
        glideReach = 0
        glideBehind = 0
        let key = LoomLayerScrolling.glideKey
        content.removeAnimation(forKey: key)
        mirror?.removeAnimation(forKey: key)
        counterKeys.remove(key)
        for sub in content.sublayers ?? [] where sub.zPosition == 1 {
            sub.removeAnimation(forKey: ScrollLayer.pinPrefix + key)
            sub.removeAnimation(forKey: LoomLayerScrolling.glidePinKey)
        }
        clearGlideLead()
        refreshAttachmentTracks()
        glideChanged?()
    }
}

final class LoomLayerGlide {
    weak var element: Element?
    var owned = false
    var settingModel = false
    var based = false
    var plan: LoomGlidePlan?
    var pendingPlanKind: LoomGlidePlanReport.Kind?
    var onPlanReportChanged: ((Element, LoomGlidePlanReport?) -> Void)?
    var onApplePlanChanged: ((Element, LoomGlidePlanPath?) -> Void)?
    private var lastPlanID: UInt64 = 0
    var base: CGFloat = 0
    var lastModel: CGFloat = 0
    var lastMaxY: CGFloat = 0
    var lastEdgeBounds: (min: CGFloat, max: CGFloat)?
    var issued = false
    var reason = "release"
    var projectsLazyRows = false
    var reachFraction: Double = 1
    var projectedUntil: CFTimeInterval?
    var releaseAfterImpact = false
    var issuedEnd: CGFloat?
    var now: (() -> CFTimeInterval)?
    var continuesStepping: (() -> Bool)?
    var maximumRefreshRate: Float?
    var steppedTime: CFTimeInterval?
    private(set) var issues = 0
    private(set) var shifted: CGFloat = 0

    var wantsFrame: Bool { owned }

    func noteIssue() { issues += 1 }

    func noteShift(_ d: CGFloat) { shifted += d }

    func nextPlanID() -> UInt64 {
        lastPlanID &+= 1
        return lastPlanID
    }

    func noteRetarget() {
        if pendingPlanKind == nil { pendingPlanKind = .retarget }
    }

    func release() {
        owned = false
        based = false
        plan = nil
        pendingPlanKind = nil
        issued = false
        issuedEnd = nil
        projectedUntil = nil
        continuesStepping = nil
        maximumRefreshRate = nil
        steppedTime = nil
        reachFraction = 1
        releaseAfterImpact = false
        LoomTraceClock.glideActive = false
    }
}

extension LoomLayerScrollMotion {
    var glideTime: CFTimeInterval {
        if let now = glide.now { return now() }
        let now = CACurrentMediaTime()
        guard let clock = view?.frameClock, clock.frameTarget > 0 else { return now }
        let period = clock.framePeriod > 0 ? clock.framePeriod : 1.0 / 60
        var t = clock.frameTarget
        if t < now { t += ceil((now - t) / period) * period }
        return t
    }

    func reportGlidePath(of layer: ScrollLayer, _ e: Element) {
        guard layer.glideChanged == nil else { return }
        layer.glideChanged = { [weak view = view, weak e] in
            guard let view, let e, !view.reportsGlidePlansOnly else { return }
            view.onGlidePath?(e)
        }
    }

    private func publishGlidePlan(_ kind: LoomGlidePlanReport.Kind, plan: LoomGlidePlan?, on e: Element, layer: ScrollLayer,
                                  at time: CFTimeInterval, from offset: CGFloat,
                                  brakeSamples: (times: [TimeInterval], offsets: [CGFloat])? = nil) {
        let publication = LoomGlidePlanPublication(id: glide.nextPlanID(), kind: kind, plan: plan, start: time,
                                                   offset: offset, content: layer.content, brakeSamples: brakeSamples)
        layer.glidePlanPublication = publication
        if let view, view.reportsGlidePlansOnly { view.onGlidePath?(e) }
        glide.onApplePlanChanged?(e, publication.path)
        glide.onPlanReportChanged?(e, publication.report)
    }

    private func publishPendingGlidePlan(on e: Element, layer: ScrollLayer, at time: CFTimeInterval) {
        guard glide.owned, glide.element === e, let plan = glide.plan, let kind = glide.pendingPlanKind else { return }
        glide.pendingPlanKind = nil
        let start = kind == .release ? plan.anchorTime : min(time, glide.now?() ?? CACurrentMediaTime())
        let offset = kind == .release ? plan.anchor : layer.glideTrack.map {
            $0.offset(at: layer.content.convertTime(start, from: nil)) + $0.position - layer.content.position.y
        } ?? e.scrollOffset.y
        publishGlidePlan(kind, plan: plan, on: e, layer: layer, at: start, from: offset)
    }

    func blendPacedStep(_ e: Element, from before: CGFloat, by dy: CGFloat?) {
        guard !glide.owned, let view, let clock = view.frameClock, clock.rateDivisor > 1, clock.framePeriod > 0,
              let layer = e.renderObject as? ScrollLayer, layer.glideTrack == nil, e.overscrollY == 0 else { return }
        let moved = e.scrollOffset.y - before
        guard abs(moved) > 0.5, dy.map({ abs(moved - $0) < 0.5 }) ?? true else { return }
        let native = clock.framePeriod / Double(clock.rateDivisor)
        let now = CACurrentMediaTime()
        var target = clock.frameTarget
        if target < now { target += ceil((now - target) / clock.framePeriod) * clock.framePeriod }
        reportGlidePath(of: layer, e)
        layer.blendTracking(by: moved, from: max(target - native, now), duration: clock.framePeriod)
    }

    func glidePlan(_ e: Element, _ layer: ScrollLayer, at t: CFTimeInterval, from y: CGFloat, velocity v: CGFloat) -> LoomGlidePlan {
        LoomGlidePlan(at: t, from: y, velocity: v, maxY: e.extendedEdgeOffset(top: false), clipHeight: e.frame.height,
                      bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false), scale: layer.contentsScale,
                      frames: glideFrames(at: t), minOpen: e.edgeOpen(top: true), maxOpen: e.edgeOpen(top: false),
                      minY: e.extendedEdgeOffset(top: true))
    }

    func glideFrames(at t: CFTimeInterval, interpolates: Bool = false) -> LoomGlideFrames {
        if interpolates {
            let target = view?.frameClock?.frameTarget ?? 0
            let phase = glide.now == nil && target > 0 ? target : t
            return LoomGlideFrames(phase: phase, period: 1 / Double(LoomFrameClock.motionSampleRate), interpolates: true)
        }
        if glide.now != nil { return LoomGlideFrames(phase: t, period: LoomGlidePlan.replayFramePeriod) }
        let rate = LoomFrameClock.screenRate(of: view?.window) ?? LoomFrameClock.mainScreenRate ?? 60
        let period = 1 / Double(max(1, rate))
        guard let clock = view?.frameClock, clock.frameTarget > 0 else { return LoomGlideFrames(phase: t, period: period) }
        return LoomGlideFrames(phase: clock.frameTarget, period: period)
    }

    func tickGlide() -> Bool {
        guard glide.owned else { return false }
        #if DEBUG
        let issues = glide.issues
        let realizedRows = view?.runtime.signpostRealizedRows ?? 0
        let signpost = LoomSignposts.begin("Loom.glide.tick", work: glide.continuesStepping != nil ? 1 : 0)
        defer {
            signpost?.end(count: glide.issues - issues, work: max(0, (view?.runtime.signpostRealizedRows ?? 0) - realizedRows))
        }
        #endif
        guard let e = glide.element, e.rendered, let layer = e.renderObject as? ScrollLayer else {
            LoomGlideTrace.log("stop reason=element-gone")
            if let layer = glide.element?.renderObject as? ScrollLayer { layer.dropGlide() }
            finishGlideStream()
            return false
        }
        let keepsSlack = e.hasEdgeExtensions
        if keepsSlack { e.keepRetiringEdgeSlack(true) }
        defer { if keepsSlack { e.keepRetiringEdgeSlack(false) } }
        let t = glideTime
        if glide.issued, layer.glideTrack == nil {
            if LoomGlideTrace.enabled, let view { LoomGlideTrace.log("stop reason=dropped-by-residual-freeze model=\(LoomGlideTrace.f(e.scrollOffset.y)) shown=\(LoomGlideTrace.f(view.glideShown(e).shown))") }
            finishGlideStream(brakedAt: min(t, glide.now?() ?? CACurrentMediaTime()))
            return false
        }
        defer { publishPendingGlidePlan(on: e, layer: layer, at: t) }
        let moved = e.scrollOffset.y - glide.lastModel
        rebaseGlide(e, layer, by: moved)
        if let plan = glide.plan, e.hasOpenEdges || plan.minOpen || plan.maxOpen,
           plan.minOpen != e.edgeOpen(top: true) || plan.maxOpen != e.edgeOpen(top: false) {
            glide.plan = plan.declaringEdges(at: t, minOpen: e.edgeOpen(top: true), maxOpen: e.edgeOpen(top: false),
                                            bounceTop: bounces(e, top: true), bounceBottom: bounces(e, top: false),
                                            minY: glide.lastEdgeBounds?.min ?? 0, maxY: glide.lastEdgeBounds?.max ?? glide.lastMaxY)
            glide.noteRetarget()
            glide.issued = false
            glide.reason = "edge-declaration"
        } else {
            refreshTouchGlideEdges(e, at: t)
        }
        if glide.releaseAfterImpact {
            stopGlide(touching: false, reason: "edge-moved-during-impact")
            return true
        }
        if let until = glide.projectedUntil, layer.glideTrack != nil, t + LoomLayerScrolling.projectionInterval * glide.reachFraction / 2 >= until {
            glide.issued = false
            glide.reason = "lookahead"
        }
        if glide.reachFraction < 1, layer.glideTrack != nil {
            glide.reachFraction = min(1, glide.reachFraction + LoomLayerScrolling.glideRampStep)
            glide.issued = false
            glide.reason = "ramp"
        }
        guard let plan = glide.plan else {
            finishGlideStream()
            return false
        }
        noteTouchGlideProgress(e, plan: plan, at: t)
        lastInput = CACurrentMediaTime()
        if let continuesStepping = glide.continuesStepping {
            return stepGlide(plan, on: e, layer, at: t, continuesStepping: continuesStepping)
        }
        if t >= plan.finish {
            let brakedAt = glide.pendingPlanKind == .retarget ? t : nil
            glide.based = false
            LoomGlideTrace.log("finish rest=\(LoomGlideTrace.f(plan.rest)) model=\(LoomGlideTrace.f(e.scrollOffset.y))")
            layer.dropGlide()
            glide.issued = false
            _ = setGlideModel(e, plan.rest, at: t)
            glide.lastModel = e.scrollOffset.y
            glide.plan = nil
            finishGlideStream(brakedAt: brakedAt)
            return true
        }
        let y = plan.offset(at: t)
        if glide.based { layer.glideLead = y - glide.base }
        updateLookahead(layer, plan, at: t, model: y)
        glide.settingModel = true
        let inner = setGlideModel(e, y, prepare: !glide.based, at: t)
        glide.settingModel = false
        rebaseGlide(e, layer, by: inner)
        refreshTouchGlideEdges(e, at: t)
        glide.lastModel = e.scrollOffset.y
        guard let current = glide.plan else { return true }
        if !glide.issued || layer.glideTrack == nil {
            issueGlide(current, on: e, layer, at: min(t, glide.now?() ?? CACurrentMediaTime()))
        }
        layer.holdGlidePins(model: e.scrollOffset.y, maximumRate: glide.maximumRefreshRate)
        if LoomGlideTrace.enabled, let view {
            let o = view.glideShown(e)
            let readAt = CACurrentMediaTime()
            let frameOffset = layer.glideTrack.map {
                $0.offset(at: layer.content.convertTime(t, from: nil)) + $0.position - layer.content.position.y
            } ?? o.model
            LoomGlideTrace.log("tick t=\(String(format: "%.4f", t - LoomTraceClock.origin)) readAt=\(String(format: "%.4f", readAt - LoomTraceClock.origin)) frameOffset=\(LoomGlideTrace.f(frameOffset)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) track=\(LoomGlideTrace.f(o.track)) lead=\(LoomGlideTrace.f(o.lead)) v=\(LoomGlideTrace.f(current.speed(at: t))) end=\(LoomGlideTrace.f(current.rest)) reach=\(LoomGlideTrace.f(layer.glideReach)) content=\(LoomGlideTrace.f(e.contentSize.height)) \(view.glideRowStats(e, shown: frameOffset))")
        }
        return true
    }

    private func stepGlide(_ plan: LoomGlidePlan, on e: Element, _ layer: ScrollLayer, at time: CFTimeInterval, continuesStepping: () -> Bool) -> Bool {
        glide.steppedTime = time
        let y = plan.offset(at: time)
        glide.settingModel = true
        _ = setGlideModel(e, y, at: time)
        glide.settingModel = false
        guard glide.owned, glide.element === e, glide.steppedTime == time,
              e.renderObject as? ScrollLayer === layer else { return true }
        rebaseGlide(e, layer, by: e.scrollOffset.y - y)
        refreshTouchGlideEdges(e, at: time)
        glide.lastModel = e.scrollOffset.y
        guard let current = glide.plan else { return true }
        if time >= current.finish {
            finishGlideStream(brakedAt: glide.pendingPlanKind == .retarget ? time : nil)
        } else if !continuesStepping() {
            glide.continuesStepping = nil
            glide.steppedTime = nil
            glide.reason = "display-link-handoff"
            updateLookahead(layer, current, at: time, model: e.scrollOffset.y)
            issueGlide(current, on: e, layer, at: time, firstOffset: -layer.content.position.y)
        }
        return true
    }

    private func issueGlide(_ plan: LoomGlidePlan, on e: Element, _ layer: ScrollLayer, at time: CFTimeInterval, firstOffset: CGFloat? = nil) {
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan.keyframes", count: layer.glideTrack?.times.count ?? 0)
        #endif
        let horizon = time + LoomLayerScrolling.projectionInterval * glide.reachFraction
        glide.projectedUntil = glide.projectsLazyRows && plan.finish > horizon && abs(plan.offset(at: horizon) - plan.rest) > 0.5 ? horizon : nil
        let join = min(max(time, plan.anchorTime), glide.projectedUntil ?? plan.finish)
        let old = layer.glideTrack
        let start = old == nil ? time : max(time, join)
        let sampled = plan.samples(from: start, until: glide.projectedUntil)
        var times = sampled.times.map { layer.content.convertTime($0, from: nil) }
        var offsets = sampled.offsets
        if let firstOffset { offsets[0] = firstOffset }
        if let old, start > time, let end = times.first {
            let begin = layer.content.convertTime(time, from: nil)
            let prefix = [begin] + old.times.filter { $0 > begin && $0 < end }
            times = prefix + times
            offsets = prefix.map { old.offset(at: $0) + old.position - layer.content.position.y } + offsets
        }
        #if DEBUG
        defer { signpost?.end(count: times.count, work: glide.projectedUntil != nil ? 1 : 0) }
        #endif
        glide.base = e.scrollOffset.y - layer.glideLead
        glide.based = true
        layer.issueGlide(LoomGlideTrack(times: times, offsets: offsets, position: layer.content.position.y, interpolates: plan.frames.interpolates),
                         maximumRate: glide.maximumRefreshRate)
        if LoomGlideTrace.enabled, let view {
            LoomGlideTrace.log("issue reason=\(glide.reason) oldEnd=\(glide.issuedEnd.map { LoomGlideTrace.f($0) } ?? "-") newEnd=\(LoomGlideTrace.f(plan.rest)) shown=\(LoomGlideTrace.f(view.glideShown(e).shown)) model=\(LoomGlideTrace.f(e.scrollOffset.y)) position=\(LoomGlideTrace.f(layer.content.position.y)) samples=\(times.count) span=\(String(format: "%.3f", (times.last ?? 0) - (times.first ?? 0))) sampleHz=\(1 / plan.frames.period) linear=\(plan.frames.interpolates) requestedHz=\(glide.maximumRefreshRate ?? 0)")
        }
        glide.issued = true
        glide.issuedEnd = plan.rest
        glide.noteIssue()
    }

    private func updateLookahead(_ layer: ScrollLayer, _ plan: LoomGlidePlan, at t: CFTimeInterval, model y: CGFloat) {
        let interval = LoomLayerScrolling.projectionInterval * glide.reachFraction
        let travel = abs(plan.offset(at: t + interval) - y)
        let reach = min(max(travel, plan.speed(at: t) * interval), abs(plan.rest - y))
        layer.glideReach = reach > 1 ? reach * (plan.rest >= y ? 1 : -1) : 0
        let now = min(t, glide.now?() ?? CACurrentMediaTime())
        layer.glideBehind = plan.offset(at: now) - y
    }

    func rebaseGlide(_ e: Element, _ layer: ScrollLayer, by delta: CGFloat? = nil) {
        guard glide.owned, glide.element === e, !glide.settingModel else { return }
        let moved = delta ?? (e.scrollOffset.y - glide.lastModel)
        let naturalMax = e.maxScrollOffset
        if e.hasEdgeExtensions || glide.lastEdgeBounds != nil,
           rebaseExtendedEdges(e, layer, moved: moved, naturalMax: naturalMax) { return }
        guard abs(moved) > 0.000001 || naturalMax != glide.lastMaxY else { return }
        let maxY = glide.lastEdgeBounds?.max ?? naturalMax
        glide.base += moved
        glide.lastModel = e.scrollOffset.y
        glide.lastMaxY = naturalMax
        glide.noteShift(moved)
        guard let plan = glide.plan else { return }
        #if DEBUG
        let signpost = LoomSignposts.begin("Loom.glide.plan.retarget", count: plan.touchFlight?.samples.count ?? 0, work: moved != 0 ? 1 : 0)
        #endif
        let touchTime = plan.touchFlight.map { _ in glide.steppedTime ?? glide.now?() ?? CACurrentMediaTime() }
        let shifted: LoomGlidePlan
        if let steppedTime = glide.steppedTime {
            shifted = plan.rebasingSteppedFlight(by: moved, maxY: maxY, at: steppedTime)
        } else {
            shifted = plan.translated(by: moved, maxY: maxY, at: touchTime)
        }
        #if DEBUG
        signpost?.end(count: shifted.touchFlight?.samples.count ?? 0)
        #endif
        glide.plan = shifted
        let bounceChanged = (shifted.bounceTime == nil) != (plan.bounceTime == nil)
        let bounceShift = abs((shifted.bounceTime ?? 0) - (plan.bounceTime ?? 0))
        if moved != 0 || bounceChanged || bounceShift > plan.frames.period || abs(shifted.rest - (plan.rest + moved)) > 0.5 {
            glide.noteRetarget()
        }
        if layer.glideTrack != nil {
            layer.glideTrack?.translation += moved
            layer.glideTrack?.position -= moved
            layer.refreshAttachmentTracks()
            let now = touchTime ?? glide.now?() ?? CACurrentMediaTime()
            let bounceMoved = bounceChanged || bounceShift > 1e-9
            if plan.touchFlight != nil && (plan.isBouncing(at: now) || maxY != plan.maxY) {
                glide.reason = "touch-bounds"
                glide.issued = false
            } else if bounceMoved || abs(shifted.rest - (plan.rest + moved)) > 0.001 {
                if plan.touchFlight != nil {
                    glide.reason = "touch-bounds"
                    glide.issued = false
                } else if plan.isBouncing(at: now) {
                    glide.releaseAfterImpact = true
                } else if let hit = shifted.bounceTime, hit < (plan.bounceTime ?? .infinity) {
                    glide.reason = "edge"
                    issueGlide(shifted, on: e, layer, at: now)
                } else {
                    glide.reason = "edge"
                    glide.issued = false
                }
            } else if !glide.projectsLazyRows, moved != moved.rounded(), !plan.isBouncing(at: now) {
                glide.reason = "rebase"
                glide.issued = false
            }
        }
        if glide.pendingPlanKind == .retarget, let view, view.isUpdating || view.isApplyingScroll {
            view.performAfterScrollUpdate { [weak self, weak e, weak layer] in
                guard let self, let e, let layer, e.renderObject as? ScrollLayer === layer else { return }
                self.publishPendingGlidePlan(on: e, layer: layer, at: self.glideTime)
            }
        }
    }

    private func rebaseExtendedEdges(_ e: Element, _ layer: ScrollLayer, moved: CGFloat, naturalMax: CGFloat) -> Bool {
        let minY = e.extendedEdgeOffset(top: true)
        let maxY = e.extendedEdgeOffset(top: false)
        let previousMin = glide.lastEdgeBounds?.min ?? 0
        let previousMax = glide.lastEdgeBounds?.max ?? glide.lastMaxY
        glide.lastEdgeBounds = e.hasEdgeExtensions ? (minY, maxY) : nil
        let topChanged = minY != previousMin
        let bottomChanged = maxY - naturalMax != previousMax - glide.lastMaxY
        guard let plan = glide.plan, topChanged || bottomChanged else { return false }
        let naturalChanged = naturalMax != glide.lastMaxY
        glide.lastMaxY = naturalMax
        if plan.minOpen != e.edgeOpen(top: true) || plan.maxOpen != e.edgeOpen(top: false) { return true }
        let now = glide.steppedTime ?? glide.now?() ?? CACurrentMediaTime()
        let reachesTop = topChanged && !plan.minOpen && plan.reachesEdge(top: true, between: previousMin, and: minY, at: now)
        let reachesBottom = bottomChanged && !plan.maxOpen && plan.reachesEdge(top: false, between: previousMax, and: maxY, at: now)
        if moved == 0, !naturalChanged, !reachesTop, !reachesBottom {
            glide.plan = plan.updatingUnusedBounds(minY: minY, maxY: maxY)
            return true
        }
        glide.base += moved
        glide.lastModel = e.scrollOffset.y
        glide.noteShift(moved)
        let shown = layer.glideTrack.map {
            $0.offset(at: layer.content.convertTime(now, from: nil)) + $0.position - layer.content.position.y
        } ?? e.scrollOffset.y
        let replacement = plan.replacingBounds(at: now, from: shown, minY: minY, maxY: maxY, moved: moved)
        glide.plan = replacement
        glide.noteRetarget()
        glide.reason = "extended-bounds"
        glide.issued = false
        if layer.glideTrack != nil {
            updateLookahead(layer, replacement, at: now, model: e.scrollOffset.y)
            issueGlide(replacement, on: e, layer, at: now, firstOffset: shown)
        }
        publishPendingGlidePlan(on: e, layer: layer, at: now)
        return true
    }

    private func setGlideModel(_ e: Element, _ y: CGFloat, prepare: Bool = false, at time: CFTimeInterval? = nil) -> CGFloat {
        let before = onUserScrollStep != nil ? e.scrollOffset.y : y
        let clamped = e.clampToDeclaredEdges(y)
        var inner: CGFloat = 0
        if y == clamped {
            if prepare || e.scrollOffset.y != y || e.overscrollY != 0 {
                e.scrollOffset.y = y
                place(e, y, force: true)
                inner = e.scrollOffset.y - y
            }
        } else {
            place(e, y)
        }
        (e.renderObject as? ScrollLayer)?.flashIndicator()
        if let time, let onUserScrollStep, y != before { onUserScrollStep(e, y - before, time) }
        return inner
    }

    func stopGlide(touching: Bool, reason: @autoclosure () -> String = "", at time: CFTimeInterval? = nil,
                   usingPresentation: Bool = false, brakeUntil: CFTimeInterval? = nil) {
        guard glide.owned else { return }
        if LoomGlideTrace.enabled, let e = glide.element, let view {
            let o = view.glideShown(e)
            LoomGlideTrace.log("stop reason=\(reason()) touching=\(touching) at=\(LoomGlideTrace.f(glide.plan?.offset(at: glideTime) ?? e.scrollOffset.y)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown))")
        }
        let element = glide.element
        let shift = (element?.scrollOffset.y ?? 0) - glide.lastModel
        let steppedOffset = glide.continuesStepping == nil ? nil : glide.lastModel
        let brakePlan = brakeUntil == nil ? nil : glide.plan
        let brakeRate = brakeUntil == nil ? nil : glide.maximumRefreshRate
        glide.release()
        syncTouchReleaseFrameRate()
        guard let e = element, e.rendered, let layer = e.renderObject as? ScrollLayer else {
            element?.keepRetiringEdgeSlack(false)
            element?.retireEdgeSlack()
            if let element { notifyGlidePlanEnded(element) }
            return
        }
        let s = state(e)
        let now = time ?? glide.now?() ?? CACurrentMediaTime()
        let stop = brakePlan.flatMap { plan in brakeUntil.map { min($0, plan.finish) } }
        let braking = stop.map { $0 > now + 1e-6 } ?? false
        let y = layer.glideTrack?.offset(at: layer.content.convertTime(now, from: nil)) ?? steppedOffset ?? e.scrollOffset.y
        let presented = usingPresentation && glide.now == nil && layer.glideTrack != nil ? layer.presentedGlideOffset : nil
        var brakeSamples: (times: [TimeInterval], offsets: [CGFloat])?
        if e.hasEdgeExtensions { e.keepRetiringEdgeSlack(true) }
        LoomFrameCommit.frame(bracket: true) {
            layer.dropGlide()
            if presented != nil, layer.hasResiduals || layer.revealFrom != nil {
                layer.cancelReveal()
                layer.dropResiduals()
            }
            if let brakePlan, let stop, braking {
                let endingOffset = brakePlan.offset(at: stop) + shift
                _ = setGlideModel(e, endingOffset, at: now)
                let settledOffset = e.scrollOffset.y
                let adjustment = shift + settledOffset - endingOffset
                let samples = brakePlan.samples(from: now, until: stop)
                let times = samples.times.map { layer.content.convertTime($0, from: nil) }
                var offsets = samples.offsets.map { $0 + adjustment }
                offsets[offsets.count - 1] = settledOffset
                brakeSamples = (samples.times, offsets)
                let brake = LoomGlideTrack(times: times, offsets: offsets, position: layer.content.position.y,
                                           interpolates: brakePlan.frames.interpolates)
                layer.issueGlide(brake, maximumRate: brakeRate)
                if let end = times.last {
                    let hostEnd = layer.content.convertTime(end + LoomGlidePlan.hold, to: nil)
                    if hostEnd.isFinite {
                        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, hostEnd - CACurrentMediaTime())) { [weak layer] in
                            guard let layer, layer.glideTrack?.times == times else { return }
                            layer.dropGlide()
                        }
                    }
                }
            } else {
                _ = setGlideModel(e, presented ?? (y + shift), at: now)
            }
        }
        latched = nil
        e.keepRetiringEdgeSlack(false)
        e.retireEdgeSlack()
        publishGlidePlan(.brake, plan: nil, on: e, layer: layer, at: now, from: e.scrollOffset.y, brakeSamples: brakeSamples)
        endLive(s, e)
        notifyGlidePlanEnded(e)
        if e.overscrollY != 0, !touching, !startPhysicsGlide(e, velocity: 0) {
            place(e, e.clampToDeclaredEdges(e.scrollOffset.y), force: true)
        }
    }

    private func finishGlideStream(brakedAt time: CFTimeInterval? = nil) {
        LoomGlideTrace.log("stream.end model=\(glide.element.map { LoomGlideTrace.f($0.scrollOffset.y) } ?? "-")")
        guard let e = glide.element else {
            glide.release()
            syncTouchReleaseFrameRate()
            return
        }
        let s = state(e)
        glide.release()
        e.keepRetiringEdgeSlack(false)
        e.retireEdgeSlack()
        syncTouchReleaseFrameRate()
        latched = nil
        if let layer = e.renderObject as? ScrollLayer {
            if let time {
                publishGlidePlan(.brake, plan: nil, on: e, layer: layer, at: time, from: e.scrollOffset.y)
            } else {
                layer.glidePlanPublication = nil
            }
        }
        endLive(s, e)
        notifyGlidePlanEnded(e)
    }

    private func notifyGlidePlanEnded(_ element: Element) {
        glide.onApplePlanChanged?(element, nil)
        glide.onPlanReportChanged?(element, nil)
    }

    func resetGlide(_ e: Element) {
        guard glide.element === e else { return }
        stopGlide(touching: true, reason: "programmatic-scroll")
    }
}

extension LoomView {
    @_spi(LoomBench) public func setGlideReplayClock(_ clock: (() -> CFTimeInterval)?) {
        layerScrollMotion.glide.now = clock
    }

    @_spi(LoomBench) public func stepGlideReplay(_ interval: CFTimeInterval) {
        layerScrollMotion.tick(interval)
    }

    public static var glideActive: Bool { LoomTraceClock.glideActive }
    public static var glideAnimationKey: String { LoomLayerScrolling.glideKey }

    public var glideIssues: Int { layerScroll?.glide.issues ?? 0 }
    public var glideShifted: CGFloat { layerScroll?.glide.shifted ?? 0 }
}

enum LoomGlideTrace {
    #if DEBUG || LOOM_BENCH
    private static let file: FileHandle? = {
        guard let path = ProcessInfo.processInfo.environment["LOOM_GLIDE_TRACE_FILE"], !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()

    static let enabled: Bool = {
        _ = LoomTraceClock.origin
        return file != nil
    }()

    static func log(_ message: @autoclosure () -> String) {
        guard enabled, let file else { return }
        let line = String(format: "%9.3f %@ glide.", CACurrentMediaTime() - LoomTraceClock.origin, Thread.isMainThread ? "M" : "q") + message() + "\n"
        file.write(Data(line.utf8))
    }

    static func f(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }
    #else
    static let enabled = false

    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    static func f(_ v: CGFloat) -> String { "" }
    #endif
}

extension LoomView {
    func glideShown(_ e: Element) -> (model: CGFloat, shown: CGFloat, track: CGFloat, lead: CGFloat) {
        guard let layer = e.renderObject as? ScrollLayer else { return (e.scrollOffset.y, e.scrollOffset.y, e.scrollOffset.y, 0) }
        let shown = -(layer.content.presentation()?.position.y ?? layer.content.position.y)
        return (e.scrollOffset.y, shown, e.scrollOffset.y + layer.residualOffsetY(), layer.glideLead)
    }

    func glideRowStats(_ scroll: Element, shown: CGFloat) -> String {
        var rows = 0, unrealized = 0, noLayer = 0, unpaintedFlatRows = 0
        func hasRowContent(_ layer: CALayer) -> Bool {
            guard !layer.isHidden, layer.opacity > 0 else { return false }
            guard layer is FlatLayer, layer.contents == nil, (layer.backgroundColor?.alpha ?? 0) == 0 else { return true }
            return layer.sublayers?.contains(where: hasRowContent) == true
        }
        for fe in runtime.lazyForEaches {
            guard let (s, top) = verticalListTop(fe), s === scroll, fe.rowOffsets.count == fe.rowCount, fe.rowHeightList.count == fe.rowCount else { continue }
            let lo = shown - top, hi = lo + scroll.frame.height
            let offsets = fe.rowOffsets, heights = fe.rowHeightList
            var a = 0, b = offsets.count
            while a < b {
                let m = (a + b) / 2
                if offsets[m] + heights[m] <= lo { a = m + 1 } else { b = m }
            }
            var i = a
            while i < offsets.count, offsets[i] < hi {
                rows += 1
                if let slots = fe.lazyRows, i < slots.count, let row = slots[i] {
                    let layers = Renderer.topLayers(row).filter { $0.superlayer != nil && !$0.isHidden }
                    if layers.isEmpty { noLayer += 1 } else if !layers.contains(where: hasRowContent) { unpaintedFlatRows += 1 }
                } else {
                    unrealized += 1
                }
                i += 1
            }
        }
        return "rows=\(rows) unrealized=\(unrealized) nolayer=\(noLayer) unpainted=\(unpaintedFlatRows) empty=\(rows == unrealized + noLayer + unpaintedFlatRows ? 1 : 0)"
    }

    func traceGlideShift(_ s: Element, _ d: CGFloat, source: @autoclosure () -> String) {
        guard LoomGlideTrace.enabled, d != 0, let l = s.renderObject as? ScrollLayer, l.glideTrack != nil else { return }
        let o = glideShown(s)
        LoomGlideTrace.log("shift source=\(source()) d=\(LoomGlideTrace.f(d)) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) lead=\(LoomGlideTrace.f(o.lead)) content=\(LoomGlideTrace.f(s.contentSize.height))")
    }

    func traceGlideUpdate(_ phase: @autoclosure () -> String) {
        guard LoomGlideTrace.enabled, let m = layerScroll, m.glide.owned, let e = m.glide.element, let layer = e.renderObject as? ScrollLayer else { return }
        let o = glideShown(e)
        LoomGlideTrace.log("update.\(phase()) model=\(LoomGlideTrace.f(o.model)) shown=\(LoomGlideTrace.f(o.shown)) track=\(LoomGlideTrace.f(o.track)) lead=\(LoomGlideTrace.f(o.lead)) position=\(LoomGlideTrace.f(layer.content.position.y)) content=\(LoomGlideTrace.f(e.contentSize.height)) maxY=\(LoomGlideTrace.f(e.maxScrollOffset)) residuals=\(layer.hasResiduals) navigation=\(layer.activeNavigation != nil)")
    }
}
