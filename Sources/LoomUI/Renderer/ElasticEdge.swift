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

    static func allows(_ e: Element, atTop: Bool) -> Bool { e.kind == .scroll && (atTop ? e.style.elastic.top : e.style.elastic.bottom) }

    var isHeld: Bool { !stretch.isSettling }

    mutating func pull(_ e: Element, by dy: Double, scale: CGFloat) -> CGFloat {
        stretch.pull(from: e.scrollOffset.y, by: CGFloat(dy), along: .init(e), scale: scale)
    }

    mutating func settle(_ e: Element, velocity: Double, scale: CGFloat, at time: Double) {
        stretch.settle(from: e.scrollOffset.y, velocity: CGFloat(velocity), along: .init(e), scale: scale, at: time)
    }

    mutating func settledOffset(of e: Element, at time: Double) -> CGFloat? {
        stretch.follow(.init(e), stretched: e.overscrollY)
        return stretch.settledOffset(at: time)
    }

    func isPlaced(in e: Element) -> Bool { abs(e.overscrollY - placed.over) < 0.5 && (e.overscrollY != 0 || e.scrollOffset.y == placed.offset) }

    mutating func place(in e: Element) { placed = (e.scrollOffset.y, e.overscrollY) }
}

extension Screen {
    func pullEdge(_ p: CGPoint, dx: Double, dy: Double) -> Bool {
        if nested.values.contains(where: { $0.pullEdge($0.local(p), dx: dx, dy: dy) }) { return true }
        stepEdge()
        guard var edge = elasticEdge, let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e),
              edge.isHeld || abs(dy) > abs(dx) && !scrollRouter.isClaimed(at: clock.now) && hit(p, { $0 === e }) != nil else { return false }
        scrollRouter.lockedAxis = .vertical
        scrollRouter.ownerID = String(describing: ObjectIdentifier(e))
        scrollRouter.lastEventTime = clock.now
        let start = e.scrollOffset.y, offset = edge.pull(e, by: dy, scale: painter.scale)
        hold(edge, at: offset)
        if offset != start, e.overscrollY == 0 { dropEdge() }
        hoverAfterScroll(p)
        return true
    }

    func stretchEdge(_ p: CGPoint, by dy: Double) {
        let owner = glideOwner
        if owner == nil, let child = wheelPath.screens.last ?? child(p) { return child.stretchEdge(child.local(p), by: dy) }
        guard owner == nil || owner?.kind == .scroll,
              let e = owner?.element ?? hit(p, { $0.kind == .scroll && $0.maxScrollOffset > 0 })?.element ?? hit(p, { $0.kind == .scroll && $0.style.elastic != .none })?.element,
              ElasticEdge.allows(e, atTop: dy > 0), dy > 0 ? e.scrollOffset.y <= 0 : e.scrollOffset.y >= e.maxScrollOffset else { return }
        dropEdge()
        var edge = ElasticEdge(e, at: p)
        let offset = edge.pull(e, by: dy, scale: painter.scale)
        hold(edge, at: offset)
    }

    func bounceEdge(_ e: Element, at p: CGPoint, by dy: Double, since last: Double?) {
        guard !reducesMotion, ElasticEdge.allows(e, atTop: dy > 0), dy > 0 ? e.scrollOffset.y <= 0 : e.scrollOffset.y >= e.maxScrollOffset else { return }
        let step = last.map { min(0.1, max(1.0 / 240, clock.now - $0)) } ?? 1.0 / 60
        dropEdge()
        var edge = ElasticEdge(e, at: p)
        edge.settle(e, velocity: -dy / step, scale: painter.scale, at: clock.now)
        edge.place(in: e)
        elasticEdge = edge
        loom_host_redraw()
    }

    @discardableResult
    func releaseEdge(movedTo p: CGPoint? = nil, velocity: Double = 0) -> Bool {
        var released = false
        for child in nested.values where child.releaseEdge(movedTo: p.map(child.local), velocity: velocity) { released = true }
        guard var edge = elasticEdge, edge.isHeld, edge.point != p, let e = edge.element else { return released }
        edge.cancel()
        if reducesMotion {
            dropEdge()
        } else {
            edge.settle(e, velocity: velocity, scale: painter.scale, at: clock.now)
            elasticEdge = edge
        }
        loom_host_redraw()
        return true
    }

    func stepEdge() {
        guard var edge = elasticEdge else { return }
        guard let e = edge.element, fieldIsVisible(e), edge.isPlaced(in: e) else { return dropEdge() }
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
        guard e.overscrollY != 0, edge.isPlaced(in: e) else { return }
        apply(ScrollStep(to: min(max(0, e.scrollOffset.y), e.maxScrollOffset), of: e), to: e)
    }
}

private extension ScrollStep {
    init(to offset: CGFloat, of e: Element) {
        self.init(targetID: "", axis: .vertical, newOffset: Double(offset), consumed: Double(offset - e.scrollOffset.y))
    }
}
