final class LoomScreenReadiness {
    var isReady = false
    private var waiters: [(id: Int, action: () -> Void)] = []
    private var lastID = 0

    func wait(_ action: @escaping () -> Void) -> () -> Void {
        if isReady {
            action()
            return {}
        }
        lastID += 1
        let id = lastID
        waiters.append((id, action))
        return { [weak self] in
            self?.waiters.removeAll { $0.id == id }
        }
    }

    func finish(_ announce: () -> Void) {
        guard !isReady else { return }
        isReady = true
        announce()
        for id in waiters.map(\.id) {
            guard let index = waiters.firstIndex(where: { $0.id == id }) else { continue }
            waiters.remove(at: index).action()
        }
    }
}
