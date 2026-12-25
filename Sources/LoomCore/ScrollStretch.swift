import Foundation

public struct LoomScrollStretch {
    public struct Track: Equatable {
        static let unbounded: CGFloat = 1e8

        let furthest: CGFloat
        let length: CGFloat
        let start: Bool
        let end: Bool

        init(furthest: CGFloat, length: CGFloat, start: Bool, end: Bool) {
            (self.furthest, self.length, self.start, self.end) = (furthest, length, start, end)
        }

        public init(_ scroll: Element, bounces: Bool = true) {
            if scroll.kind == .hscroll {
                let elastic = scroll.style.stripElastic, mirrored = scroll.rightToLeft
                self.init(furthest: max(0, scroll.contentSize.width - scroll.frame.width), length: scroll.frame.width,
                          start: bounces && (mirrored ? elastic.bottom : elastic.top), end: bounces && (mirrored ? elastic.top : elastic.bottom))
            } else {
                let elastic = scroll.style.elastic
                self.init(furthest: scroll.maxScrollOffset, length: scroll.frame.height, start: bounces && elastic.top, end: bounces && elastic.bottom)
            }
        }

        public func stretches(_ offset: CGFloat) -> Bool { offset < 0 || offset > furthest }

        public func held(_ offset: CGFloat) -> CGFloat {
            min(max(offset, start ? -.infinity : 0), end ? .infinity : furthest)
        }

        package var geometry: ScrollRubberBandModel.Geometry {
            .init(minimumOffset: start ? 0 : -Double(Self.unbounded), maximumOffset: Double(max(0, furthest) + (end ? 0 : Self.unbounded)), clipHeight: Double(length))
        }

        package func glide(at time: Double, from offset: CGFloat, velocity: CGFloat, scale: CGFloat, frames: LoomGlideFrames? = nil) -> LoomGlidePlan {
            LoomGlidePlan(at: time, from: offset, velocity: velocity, maxY: furthest, clipHeight: length, bounceTop: start, bounceBottom: end, scale: scale, frames: frames)
        }
    }

    static let steps = 1.0 / 240 ... 1.0 / 30

    private var band: ScrollRubberBandModel?
    private var time: Double?
    private(set) var settling: LoomGlidePlan?

    public init() {}

    public var isSettling: Bool { settling != nil }

    package mutating func reset() { self = LoomScrollStretch() }

    package mutating func offset(after event: LoomInputEvent, from offset: CGFloat, along track: Track, scale: CGFloat, at now: Double) -> CGFloat {
        let phase = event.eventPhase, delta = event.scrollingDeltaX
        let elapsed = min(max(event.timestamp - (time ?? event.timestamp), Self.steps.lowerBound), Self.steps.upperBound)
        time = event.timestamp
        if phase.contains(.began) || phase.contains(.mayBegin) { (settling, band) = (nil, nil) }
        guard settling == nil else { return offset }
        guard !phase.isEmpty else {
            let next = offset - delta
            guard delta != 0, track.stretches(next), track.held(next) == next else { return track.held(next) }
            settle(from: offset, velocity: -delta / elapsed, along: track, scale: scale, at: now)
            return offset
        }
        let moved = delta == 0 ? offset : pull(from: offset, by: delta, along: track, scale: scale)
        if phase.contains(.ended) || phase.contains(.cancelled) { release(from: moved, along: track, scale: scale, at: now) }
        return moved
    }

    public mutating func pull(from offset: CGFloat, by delta: CGFloat, along track: Track, scale: CGFloat) -> CGFloat {
        settling = nil
        var model = band ?? ScrollRubberBandModel(geometry: track.geometry, scrollPosition: Double(offset), pointsPerPixel: Double(1 / max(1, scale)))
        model.geometry = track.geometry
        if abs(model.scrollPosition - Double(offset)) > 1e-6 { model.setScrollPosition(Double(offset)) }
        model.addDelta(Double(delta), velocity: 0)
        band = model
        return track.held(CGFloat(model.scrollPosition))
    }

    package mutating func release(from offset: CGFloat, along track: Track, scale: CGFloat, at now: Double) {
        band = nil
        if settling == nil, track.stretches(offset) { settle(from: offset, velocity: 0, along: track, scale: scale, at: now) }
    }

    public mutating func settle(from offset: CGFloat, velocity: CGFloat, along track: Track, scale: CGFloat, at now: Double) {
        band = nil
        settling = track.glide(at: now, from: offset, velocity: velocity, scale: scale)
    }

    public mutating func follow(_ track: Track) {
        guard let plan = settling, track.furthest != plan.maxY else { return }
        let atEnd = plan.anchor == 0 ? plan.momentum.initialVelocity > 0 : plan.anchor > 0
        settling = plan.translated(by: atEnd ? track.furthest - plan.maxY : 0, maxY: track.furthest)
    }

    public mutating func settledOffset(at now: Double) -> CGFloat? {
        guard let plan = settling else { return nil }
        if now >= plan.finish { settling = nil }
        return plan.offset(at: now)
    }
}

public extension Element {
    var overscrollY: CGFloat {
        let y = scrollOffset.y
        if y < 0 { return y }
        let maxY = maxScrollOffset
        return y > maxY ? y - maxY : 0
    }
}
