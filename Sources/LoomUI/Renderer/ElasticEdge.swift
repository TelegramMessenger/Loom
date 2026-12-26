import CLoomHost
import Foundation
import LoomCore

struct ElasticEdge {
    static let longestHold = 2.0
    static let smallestPull = 0.01

    private(set) weak var element: Element?
    let point: CGPoint
    var cancel: () -> Void = {}
    private var stretch = LoomScrollStretch()
    private var placed = (offset: CGFloat(0), over: CGFloat(0))

    init(_ element: Element, at point: CGPoint) {
        self.element = element
        self.point = point
    }

    var isHeld: Bool { !stretch.isSettling }

    mutating func pull(_ e: Element, by delta: Double, along track: LoomScrollStretch.Track, scale: CGFloat) -> CGFloat {
        stretch.pull(from: e.scrollPosition, by: CGFloat(delta), along: track, scale: scale)
    }

    mutating func settle(_ e: Element, velocity: Double, along track: LoomScrollStretch.Track, scale: CGFloat, at time: Double) {
        stretch.settle(from: e.scrollPosition, velocity: CGFloat(velocity), along: track, scale: scale, at: time)
    }

    mutating func settledOffset(of e: Element, at time: Double) -> CGFloat? {
        stretch.follow(.init(e), stretched: e.overscroll)
        return stretch.settledOffset(at: time)
    }

    func isPlaced(in e: Element) -> Bool { abs(e.overscroll - placed.over) < 0.5 && (e.overscroll != 0 || e.scrollPosition == placed.offset) }

    mutating func place(in e: Element) { placed = (e.scrollPosition, e.overscroll) }
}

extension Screen {
    private func track(_ e: Element) -> LoomScrollStretch.Track { .init(e, bounces: hostBounces) }

    private func stretches(_ e: Element, by delta: Double) -> Bool {
        e.kind.isScroll && (delta > 0 ? e.scrollPosition <= 0 : e.scrollPosition >= e.furthestScrollOffset) && track(e).reaches(e.scrollPosition - CGFloat(delta))
    }

    func pullEdge(_ p: CGPoint, dx: Double, dy: Double) -> Bool {
        if nested.values.contains(where: { $0.pullEdge($0.local(p), dx: dx, dy: dy) }) { return true }
        stepEdge()
        guard var edge = elasticEdge, let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e),
              case let (along, across) = e.kind == .hscroll ? (dx, dy) : (dy, dx), edge.isHeld || abs(along) > abs(across) && !scrollRouter.isClaimed(at: clock.now) && hit(p, { $0 === e }) != nil else { return false }
        scrollRouter.lockedAxis = ScrollAxis(e)
        scrollRouter.ownerID = String(describing: ObjectIdentifier(e))
        scrollRouter.lastEventTime = clock.now
        let start = e.scrollPosition, offset = edge.pull(e, by: along, along: track(e), scale: painter.scale)
        hold(edge, at: offset)
        if offset != start, e.overscroll == 0 { dropEdge() }
        hoverAfterScroll(p)
        return true
    }

    func stretchEdge(_ p: CGPoint, by delta: Double, along axis: ScrollAxis) {
        let owner = glideOwner
        if owner == nil, let child = wheelPath.screens.last ?? child(p) { return child.stretchEdge(child.local(p), by: delta, along: axis) }
        guard owner == nil || owner?.kind == .scroll,
              let e = owner?.element ?? hit(p, { $0.isScrollArea && ScrollAxis($0) == axis })?.element ?? hit(p, { axis == .vertical && $0.kind == .scroll && $0.style.elastic != .none })?.element,
              ScrollAxis(e) == axis, stretches(e, by: delta) else { return }
        dropEdge()
        var edge = ElasticEdge(e, at: p)
        let offset = edge.pull(e, by: delta, along: track(e), scale: painter.scale)
        hold(edge, at: offset)
    }

    func bounceEdge(_ e: Element, at p: CGPoint, by delta: Double, since last: Double?) {
        guard !reducesMotion, stretches(e, by: delta) else { return }
        let step = last.map { min(0.1, max(1.0 / 240, clock.now - $0)) } ?? 1.0 / 60
        dropEdge()
        var edge = ElasticEdge(e, at: p)
        edge.settle(e, velocity: -delta / step, along: track(e), scale: painter.scale, at: clock.now)
        edge.place(in: e)
        elasticEdge = edge
        loom_host_redraw()
    }

    @discardableResult
    func releaseEdge(movedTo p: CGPoint? = nil, velocity: CGPoint = .zero) -> Bool {
        var released = false
        for child in nested.values where child.releaseEdge(movedTo: p.map(child.local), velocity: velocity) { released = true }
        guard var edge = elasticEdge, edge.isHeld, edge.point != p, let e = edge.element else { return released }
        edge.cancel()
        if reducesMotion {
            dropEdge()
        } else {
            edge.settle(e, velocity: Double(e.kind == .hscroll ? velocity.x : velocity.y), along: track(e), scale: painter.scale, at: clock.now)
            elasticEdge = edge
        }
        loom_host_redraw()
        return true
    }

    func stepEdge() {
        guard var edge = elasticEdge else { return }
        guard let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e), track(e).held(e.scrollPosition) == e.scrollPosition else { return dropEdge() }
        guard !edge.isHeld else { return }
        guard let offset = edge.settledOffset(of: e, at: clock.now) else { return dropEdge() }
        e.elasticOffsets = true
        apply(ScrollStep(to: offset, of: e), to: e)
        edge.place(in: e)
        elasticEdge = edge
        if edge.isHeld { dropEdge() }
    }

    private func hold(_ held: ElasticEdge, at offset: CGFloat) {
        guard let e = held.element else { return }
        var edge = held
        edge.cancel()
        e.elasticOffsets = true
        scrollLive(ScrollStep(to: offset, of: e), on: e, precise: true)
        edge.place(in: e)
        edge.cancel = clock.schedule(Self.endsScrollAtRest ? scrollRouter.gestureTimeout : ElasticEdge.longestHold) { [weak self] in _ = self?.releaseEdge() }
        elasticEdge = edge
        loom_host_redraw()
    }

    private func dropEdge() {
        guard let edge = elasticEdge else { return }
        elasticEdge = nil
        edge.cancel()
        guard let e = edge.element else { return }
        e.elasticOffsets = false
        guard e.overscroll != 0, edge.isPlaced(in: e) else { return }
        apply(ScrollStep(to: e.clampedScrollOffset(e.scrollPosition), of: e), to: e)
    }
}

extension ScrollAxis {
    init(_ e: Element) { self = e.kind == .hscroll ? .horizontal : .vertical }
}

extension ScrollStep {
    init(to offset: CGFloat, of e: Element) {
        self.init(targetID: "", axis: ScrollAxis(e), newOffset: Double(offset), consumed: Double(offset - e.scrollPosition))
    }
}
