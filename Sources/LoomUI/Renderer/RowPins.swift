import CLoomHost
import Foundation
import LoomCore

final class RowPins {
    private struct Move {
        let start: Double
        let duration: Double
        let curve: LoomTimingCurve
        let progress: [CGFloat]
        let values: [CGFloat]

        func value(at time: Double) -> CGFloat {
            let now = CGFloat(curve.value(at: (time - start) / duration))
            let next = max(1, progress.firstIndex { $0 > now } ?? progress.count - 1), last = next - 1
            return values[last] + (values[next] - values[last]) * (now - progress[last]) / (progress[next] - progress[last])
        }
    }

    private weak var source: Screen?
    private let state = LoomRowPinState()
    private var moves: [ObjectIdentifier: [Move]] = [:]
    private var release: (duration: Double, timing: LoomTiming)?
    private var seen: LoomRowPinScrollView?
    private(set) var moved = false
    private var cancelRest: () -> Void = {}

    var isFollowing: Bool { source != nil }
    var lags: Bool { source != nil && seen != list.map { LoomRowPinScrollView(scroll: $0.scroll, rows: $0.rows) } }

    func shift(of e: Element) -> CGFloat? { state.shift(for: e, following: source != nil) }

    func pose(of e: Element, at time: Double) -> (shift: CGFloat, moves: Bool)? {
        guard let shift = shift(of: e) else { return nil }
        let active = moves[ObjectIdentifier(e)]?.filter { time < $0.start + $0.duration } ?? []
        return (active.reduce(shift) { $0 + $1.value(at: time) }, !active.isEmpty)
    }

    func follow(_ source: Screen?) {
        guard self.source !== source else { return }
        (self.source, moves) = (source, [:])
        state.resetSource()
    }

    func hold() {
        release = nil
        guard state.before == nil else { return }
        let list = list
        state.hold(scroll: list?.scroll, rows: list?.rows)
    }

    func letGo(duration: Double, timing: LoomTiming) {
        if state.before != nil { release = (duration, timing) }
    }

    func update(_ screen: Screen) {
        moved = false
        for pass in 0...4 {
            guard place(screen), pass < 4 else { return }
            screen.layOut()
        }
    }

    private func place(_ screen: Screen) -> Bool {
        state.collect(in: screen.runtime.root)
        moves = moves.filter { state.placed[$0.key] != nil }
        let list = list
        seen = list.map { LoomRowPinScrollView(scroll: $0.scroll, rows: $0.rows) }
        guard let source, let (scroll, rows) = list else { return false }
        guard state.before == nil || release != nil else { return noteScroll(LoomRowPinScrollView(scroll: scroll, rows: rows), screen) }
        let runtime = screen.runtime, time = screen.clock.advanced, offset = scroll.scrollOffset.y, viewport = scroll.frame.height
        let way = source.scrollActions.way(of: scroll, from: time), end = way.last ?? offset
        if let changed = state.updateWindow(rows: rows, at: end, viewport: viewport, in: runtime) { return changed }
        let result = state.place(scroll: scroll, rows: rows, scale: CGFloat(screen.scale), heldAlong: way.isEmpty ? [offset] : way, awayAt: end, allowHop: !screen.reducesMotion) { _, step in
            let id = ObjectIdentifier(step.element)
            moves[id] = moves[id]?.filter { time < $0.start + $0.duration }
            if let hop = step.hop {
                moves[id, default: []].append(Move(start: time, duration: LoomRowPinPlan.hopDuration, curve: LoomTimingCurve(LoomRevealMotion.far), progress: [0, 1], values: [hop, 0]))
            }
        }
        moved = result.moved
        if let release {
            self.release = nil
            let curve = LoomTimingCurve(release.timing)
            for motion in state.release(animated: release.duration > 0 && !screen.reducesMotion) {
                moves[ObjectIdentifier(motion.element), default: []].append(Move(start: time, duration: release.duration, curve: curve, progress: motion.progress, values: motion.values))
            }
        }
        let reported = LoomRowPinHeldState.report(result.changes, to: runtime)
        return noteScroll(LoomRowPinScrollView(scroll: scroll, rows: rows), screen) || reported
    }

    private func noteScroll(_ now: LoomRowPinScrollView, _ screen: Screen) -> Bool {
        guard let change = state.scrollState.moved(to: now, handler: screen.runtime.hasHandler("rowPinScroll")) else { return false }
        cancelRest()
        cancelRest = screen.clock.schedule(LoomRowPinScrollState.rest) { [weak self, weak screen] in
            _ = self?.state.scrollState.rested()
            screen?.runtime.handle("rowPinScroll", [.bool(false)])
        }
        guard change.starts else { return false }
        return screen.runtime.handle("rowPinScroll", [.bool(true)])
    }

    private var list: (scroll: Element, rows: LoomPinRows)? {
        guard let runtime = source?.runtime, let scroll = runtime.root.firstScrollDescendant else { return nil }
        return state.rowCache.rows(of: scroll, in: runtime).map { (scroll: scroll, rows: $0) }
    }
}

extension Screen {
    func pinRows(to source: Screen?) {
        painter.rowPins?.follow(source)
        loom_host_redraw()
    }

    public func holdRowPins() { painter.rowPins?.hold() }

    public func releaseRowPins(duration: Double = 0, timing: LoomTiming = .named("easeOut")) {
        painter.rowPins?.letGo(duration: duration, timing: timing)
        loom_host_redraw()
    }
}
