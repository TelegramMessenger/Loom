private struct Slot: Hashable {
    let layer: ObjectIdentifier
    let property: LoomAnimationProperty
}

private struct Change {
    let layer: LoomAnimationLayer
    let property: LoomAnimationProperty
    let destination: Double
    let timing: LoomAnimationTiming?
    let keyframes: [LoomAnimationKeyframe]
    let completion: ((Bool) -> Void)?

    var slot: Slot { Slot(layer: ObjectIdentifier(layer), property: property) }

    var isValid: Bool {
        guard destination.isFinite else { return false }
        if let timing {
            guard timing.hasFiniteParameters, timing.duration.isFinite, timing.delay.isFinite, timing.delay >= 0,
                  (timing.delay + timing.duration).isFinite else { return false }
            switch timing.kind {
            case .timing: break
            case let .bezier(a, b, c, d):
                guard (0...1).contains(a), b.isFinite, (0...1).contains(c), d.isFinite else { return false }
            case let .spring(m, k, d, t):
                guard m.isFinite, k.isFinite, d.isFinite, t.isFinite, m > 0, k > 0, d >= 0, t >= 0 else { return false }
            }
        }
        var last = 0.0
        for frame in keyframes {
            guard frame.time > last, frame.time < 1, frame.value.isFinite else { return false }
            last = frame.time
        }
        return true
    }
}

private struct Track {
    let change: Change
    let timing: LoomAnimationTiming
    let start: Double
    let end: Double
    let from: Double
    let to: Double

    func value(at time: Double) -> Double {
        let value = interpolate(timing.progress(at: time - start))
        return value.isFinite ? change.property.constrained(value) : from
    }

    private func interpolate(_ fraction: Double) -> Double {
        if change.keyframes.isEmpty { return from * (1 - fraction) + to * fraction }
        let frames = change.keyframes
        var low = 0
        var high = frames.count
        while high - low > 8 {
            let mid = low + (high - low) / 2
            if fraction <= frames[mid].time {
                high = mid
            } else {
                low = mid + 1
            }
        }
        while low < high, frames[low].time < fraction { low += 1 }
        let a = low == 0 ? LoomAnimationKeyframe(time: 0, value: from) : frames[low - 1]
        let b = low == frames.count ? LoomAnimationKeyframe(time: 1, value: to) : frames[low]
        let t = (fraction - a.time) / (b.time - a.time)
        return a.value * (1 - t) + b.value * t
    }
}

public final class LoomAnimationTimeline {
    public struct Transaction {
        fileprivate var changes: [Change] = []
        fileprivate var last: [Slot: Int] = [:]

        public mutating func set(_ layer: LoomAnimationLayer, _ property: LoomAnimationProperty, to value: Double,
                                 timing: LoomAnimationTiming? = nil, keyframes: [LoomAnimationKeyframe] = [],
                                 completion: ((Bool) -> Void)? = nil) {
            let change = Change(layer: layer, property: property, destination: value, timing: timing,
                                keyframes: keyframes, completion: completion)
            last[change.slot] = changes.count
            changes.append(change)
        }
    }

    private let render: ([LoomAnimationUpdate]) -> Void
    private var time = 0.0
    private var active: [Track] = []
    private var rendering = false
    private var pending: [(Transaction, Double)] = []

    public init(render: @escaping ([LoomAnimationUpdate]) -> Void = { _ in }) {
        self.render = render
    }

    public var hasAnimations: Bool { !active.isEmpty }

    public func makeLayer(_ state: LoomLayerState = .init()) -> LoomAnimationLayer {
        LoomAnimationLayer(state, timeline: self)
    }

    public func remove(_ layer: LoomAnimationLayer) {
        guard layer.timeline === self else { return }
        layer.timeline = nil
        var cancelled: [(Bool) -> Void] = []
        active.removeAll { track in
            guard track.change.layer === layer else { return false }
            if let callback = track.change.completion { cancelled.append(callback) }
            return true
        }
        for callback in cancelled { callback(false) }
    }

    public func commit(at time: Double, _ changes: (inout Transaction) -> Void) {
        var transaction = Transaction()
        changes(&transaction)
        apply(transaction, at: time)
    }

    public func advance(to time: Double) {
        apply(Transaction(), at: time)
    }

    private func apply(_ transaction: Transaction, at timestamp: Double) {
        if rendering {
            pending.append((transaction, timestamp))
            return
        }
        applyNow(transaction, at: timestamp)
    }

    func performRender(_ body: () -> Void) {
        if rendering {
            body()
            return
        }
        rendering = true
        body()
        var index = 0
        while index < pending.count {
            let (batch, timestamp) = pending[index]
            index += 1
            applyNow(batch, at: timestamp)
        }
        if index > 0 { pending.removeAll() }
        rendering = false
    }

    private func applyNow(_ transaction: Transaction, at timestamp: Double) {
        guard timestamp.isFinite else {
            for change in transaction.changes { change.completion?(false) }
            return
        }
        time = max(time, timestamp)
        let now = time
        var updates: [LoomAnimationUpdate] = []
        var callbacks: [((Bool) -> Void, Bool)] = []
        func finish(_ change: Change, _ success: Bool) {
            if let callback = change.completion { callbacks.append((callback, success)) }
        }
        func present(_ change: Change, _ value: Double) {
            guard value != change.layer.presentation[change.property] else { return }
            change.layer.presentation[change.property] = value
            updates.append(LoomAnimationUpdate(layer: change.layer, property: change.property, value: value))
        }

        updates.reserveCapacity(active.count)
        var starts: [Slot: Double] = [:]
        active.removeAll { track in
            let change = track.change
            let done = now > track.start && now >= track.end
            let value = done ? track.to : track.value(at: now)
            if !transaction.changes.isEmpty, let index = transaction.last[change.slot],
               transaction.changes[index].isValid {
                starts[change.slot] = value
                finish(change, done)
                return true
            }
            present(change, value)
            if done { finish(change, true) }
            return done
        }

        for (index, change) in transaction.changes.enumerated() {
            guard change.layer.timeline === self, transaction.last[change.slot] == index, change.isValid else {
                finish(change, false)
                continue
            }
            let from = starts[change.slot] ?? change.layer.presentation[change.property]
            let to = change.property.constrained(change.destination)
            change.layer.model[change.property] = to
            if let timing = change.timing, timing.duration > 0,
               !change.keyframes.isEmpty || LoomBasicAnimation(from: from, to: to, duration: timing.duration) != nil {
                let end = (now + (timing.delay + timing.duration)).nextDown.nextDown
                active.append(Track(change: change, timing: timing, start: now, end: end, from: from, to: to))
                present(change, from)
            } else {
                present(change, to)
                finish(change, true)
            }
        }

        if !updates.isEmpty { performRender { render(updates) } }
        for (callback, success) in callbacks { callback(success) }
    }
}
