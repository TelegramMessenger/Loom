final class ReplayQueue {
    private(set) var time: Double?
    private var pending: [(due: Double, work: () -> Void)] = []

    func begin() {
        pending.removeAll()
        time = 0
    }

    func schedule(at due: Double, _ work: @escaping () -> Void) { pending.append((due, work)) }

    func schedule(after delay: Double, _ work: @escaping () -> Void) { schedule(at: (time ?? 0) + delay, work) }

    func advance(to now: Double) {
        time = now
        while let next = pending.indices.min(by: { pending[$0].due < pending[$1].due }), pending[next].due <= now {
            pending.remove(at: next).work()
        }
    }

    func end() {
        pending.removeAll()
        time = nil
    }
}
