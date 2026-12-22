import Foundation
import LoomCore

final class Reorder {
    private enum Phase { case pending, held, landing }

    private struct Slide {
        let from: CGPoint
        let start: Double
        let duration: Double
        let curve: LoomTimingCurve

        func remaining(at time: Double) -> CGPoint {
            let left = CGFloat(1 - curve.value(at: (time - start) / duration))
            return CGPoint(x: from.x * left, y: from.y * left)
        }
    }

    static let holdDelay = 0.35
    private static let slack: CGFloat = 2
    private static let gridThreshold: CGFloat = 4

    let loop: Element
    let row: Element
    let container: Element
    let from: Int
    let horizontal: Bool
    let grid: Bool
    let hold: Bool
    var pointer: CGPoint
    var cancelHold: (() -> Void)?
    private(set) var hole: Int
    private let session: LoomLayoutSession
    private let range: ClosedRange<Int>
    private let pressedContent: Affine
    private let pressedSlot: CGRect
    private var down: CGPoint
    private var grab = CGPoint.zero
    private var origin = CGPoint.zero
    private var order: [Int]?
    private var slots: [CGRect] = []
    private var phase = Phase.pending
    private var followed = false
    private var settling: Slide?
    private var gapSliding: Slide?
    private var slides: [ObjectIdentifier: Slide] = [:]

    init?(_ loop: Element, _ row: Element, session: LoomLayoutSession, at p: CGPoint) {
        guard let container = row.layoutChildren.first?.layoutParent, let index = loop.reorderIndex(of: row), let range = loop.movableRange(around: index),
              let back = Painter.content(container).inverse else { return nil }
        (self.loop, self.row, self.container, self.session, self.range) = (loop, row, container, session, range)
        (from, hole, pointer, down) = (index, index, p, p)
        horizontal = container.rowLineIsHorizontal
        hold = loop.style.hold
        grid = loop.isLazyGrid || container.kind == .grid && row.layoutChildren.count == 1
        pressedContent = back
        pressedSlot = Self.slot(row)
    }

    var isPending: Bool { phase == .pending }
    var isHeld: Bool { phase == .held }
    var isLanding: Bool { phase == .landing }
    var isLifted: Bool { phase != .pending }
    var isStill: Bool { abs(pointer.x - down.x) <= Self.slack && abs(pointer.y - down.y) <= Self.slack }
    var hasPlate: Bool { !hold && !horizontal }
    var slot: CGRect { Self.slot(row) }

    var isCurrent: Bool {
        guard row.parent === loop, loop.reorderIndex(of: row) == hole, loop.displayOrder == order else { return false }
        var top = loop
        while let parent = top.parent { top = parent }
        return top === session.runtime.root
    }

    var scroll: Element? {
        var node: Element? = container
        while let e = node {
            if e.kind == (horizontal ? .hscroll : .scroll) { return e }
            node = e.parent
        }
        return nil
    }

    private static func slot(_ row: Element) -> CGRect {
        let slot = row.layoutChildren.reduce(CGRect.null) { $0.union($1.frame) }
        return slot.isNull ? .zero : slot
    }

    private func content(_ p: CGPoint) -> CGPoint { Painter.content(container).inverse?.apply(p) ?? p }

    func leavesRow(_ p: CGPoint) -> Bool {
        if hold { return false }
        if grid { return hypot(p.x - down.x, p.y - down.y) > Self.gridThreshold }
        let at = pressedContent.apply(p)
        return horizontal ? at.x < pressedSlot.minX || at.x >= pressedSlot.maxX : at.y < pressedSlot.minY || at.y >= pressedSlot.maxY
    }

    func lift() -> Bool {
        order = loop.displayOrder
        guard isCurrent else { return false }
        if hold { down = pointer }
        let pressed = pressedContent.apply(down)
        grab = CGPoint(x: pressed.x - pressedSlot.minX, y: pressed.y - pressedSlot.minY)
        origin = slot.origin
        if !loop.isLazy { slots = loop.rowSlots(in: container) }
        phase = .held
        return true
    }

    func position(at time: Double) -> CGPoint {
        let base = phase == .held && followed ? target : slot.origin, left = settling?.remaining(at: time) ?? .zero
        return CGPoint(x: base.x + left.x, y: base.y + left.y)
    }

    private var target: CGPoint {
        let p = content(pointer)
        var at = CGPoint(x: (p.x - grab.x).rounded(), y: (p.y - grab.y).rounded())
        if grid { return at }
        let edge = scroll.map { content(Painter.content($0).apply(.zero)) }
        if horizontal {
            at = CGPoint(x: max(edge?.x ?? -.infinity, at.x), y: origin.y)
        } else {
            at = CGPoint(x: origin.x, y: max(edge?.y ?? content(.zero).y, at.y))
        }
        return at
    }

    func follow(at time: Double) {
        guard !followed else { return }
        let start = slot.origin
        followed = true
        if !grid, !(horizontal && hold) {
            let end = target
            settling = Slide(from: CGPoint(x: start.x - end.x, y: start.y - end.y), start: time, duration: 0.2, curve: LoomTimingCurve(.named("easeOut")))
        }
    }

    func moveHole(in size: CGSize, at time: Double) {
        guard let found = loop.reorderTarget(at: content(pointer), moving: row, from: hole, slots: slots, in: container, grid: grid) else { return }
        var index = min(max(found, range.lowerBound), range.upperBound)
        if loop.isLazy {
            let step = index < hole ? -1 : 1
            var reached = hole
            while reached != index, let next = session.runtime.realize(loop, row: reached + step), next.isMovableRow { reached += step }
            index = reached
        }
        guard index != hole else { return }
        var before: [ObjectIdentifier: (link: ElementLink, origin: CGPoint)] = [:]
        for other in loop.children where other !== row {
            let at = Self.slot(other).origin, shift = slide(of: other, at: time)
            before[ObjectIdentifier(other)] = (other.link, CGPoint(x: at.x + shift.x, y: at.y + shift.y))
        }
        let left = gapSlide(at: time), old = CGPoint(x: slot.minX + left.x, y: slot.minY + left.y)
        guard shift(to: index, in: size) else { return }
        slides = [:]
        for other in loop.children {
            let id = ObjectIdentifier(other)
            if let start = before[id], start.link === other.link { slides[id] = slide(from: start.origin, to: Self.slot(other).origin, at: time) }
        }
        gapSliding = slide(from: old, to: slot.origin, at: time)
    }

    private func shift(to index: Int, in size: CGSize) -> Bool {
        let offsets = scrolls.map { ($0, $0.scrollOffset, $0.sticksToBottom) }
        guard session.runtime.moveRow(loop, from: hole, to: index) else { return false }
        hole = index
        order = loop.displayOrder
        _ = session.layout(in: size)
        for (e, offset, sticks) in offsets {
            e.scrollOffset = offset
            e.sticksToBottom = sticks
        }
        return true
    }

    private var scrolls: [Element] {
        var found: [Element] = [], node: Element? = container
        while let e = node {
            if e.kind.isScroll { found.append(e) }
            node = e.parent
        }
        return found
    }

    func revert(in size: CGSize) {
        if hole != from, isCurrent { _ = shift(to: from, in: size) }
    }

    func drop(at time: Double) -> Double {
        let at = position(at: time), slot = slot.origin
        phase = .landing
        settling = slide(from: at, to: slot, at: time)
        return settling?.duration ?? 0
    }

    private func slide(from: CGPoint, to: CGPoint, at time: Double) -> Slide? {
        guard from != to else { return nil }
        return Slide(from: CGPoint(x: from.x - to.x, y: from.y - to.y), start: time, duration: hold ? 0.2 : 0.25, curve: LoomTimingCurve(.named(hold ? "easeOut" : "default")))
    }

    func slide(of row: Element, at time: Double) -> CGPoint { slides[ObjectIdentifier(row)]?.remaining(at: time) ?? .zero }

    func gapSlide(at time: Double) -> CGPoint { gapSliding?.remaining(at: time) ?? .zero }

    func isMoving(at time: Double) -> Bool {
        func moves(_ slide: Slide?) -> Bool { slide.map { time < $0.start + $0.duration } ?? false }
        return moves(settling) || moves(gapSliding) || slides.values.contains { moves($0) }
    }
}
