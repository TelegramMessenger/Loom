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
            let isStrip = scroll.kind == .hscroll, elastic = isStrip ? scroll.style.stripElastic : scroll.style.elastic, mirrored = isStrip && scroll.rightToLeft
            self.init(furthest: scroll.furthestScrollOffset, length: isStrip ? scroll.frame.width : scroll.frame.height,
                      start: bounces && (mirrored ? elastic.bottom : elastic.top), end: bounces && (mirrored ? elastic.top : elastic.bottom))
        }

        public func stretches(_ offset: CGFloat) -> Bool { offset < 0 || offset > furthest }

        public func reaches(_ offset: CGFloat) -> Bool { stretches(offset) && held(offset) == offset }

        public func stretches(_ element: Element, by delta: CGFloat) -> Bool {
            element.kind.isScroll && (delta > 0 ? element.scrollPosition <= 0 : element.scrollPosition >= element.furthestScrollOffset) && reaches(element.scrollPosition - delta)
        }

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
    private var placed = (offset: CGFloat(0), over: CGFloat(0))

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
            guard delta != 0, track.reaches(next) else { return track.held(next) }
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

    public mutating func follow(_ track: Track, stretched: CGFloat) {
        guard let plan = settling, track.furthest != plan.maxY else { return }
        settling = stretched == 0 ? nil : plan.translated(by: stretched > 0 ? track.furthest - plan.maxY : 0, maxY: track.furthest)
    }

    public mutating func settledOffset(at now: Double) -> CGFloat? {
        guard let plan = settling else { return nil }
        if now >= plan.finish { settling = nil }
        return plan.offset(at: now)
    }

    public func isPlaced(in element: Element) -> Bool {
        abs(element.overscroll - placed.over) < 0.5 && (element.overscroll != 0 || element.scrollPosition == placed.offset)
    }
    public mutating func place(in element: Element) { placed = (element.scrollPosition, element.overscroll) }
    public mutating func bounce(_ element: Element, by delta: CGFloat, since last: Double?, at now: Double, along track: Track, scale: CGFloat) {
        settle(from: element.scrollPosition, velocity: -delta / CGFloat(last.map { min(0.1, max(1.0 / 240, now - $0)) } ?? 1.0 / 60), along: track, scale: scale, at: now)
        place(in: element)
    }
    public mutating func settledOffset(of element: Element, at now: Double) -> CGFloat? {
        follow(.init(element), stretched: element.overscroll)
        return settledOffset(at: now)
    }
}

public extension Element {
    var overscrollY: CGFloat { scrollOffset.y - min(max(0, scrollOffset.y), maxScrollOffset) }
}
