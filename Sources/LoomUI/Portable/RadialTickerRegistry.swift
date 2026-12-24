import Foundation

final class LoomRadialTickerRegistry<Item: AnyObject> {
    private struct WeakBox {
        weak var value: Item?
    }

    private var entries: [WeakBox] = []
    private var cancel: (() -> Void)?

    var isRunning: Bool { cancel != nil }
    var count: Int { entries.reduce(0) { $0 + ($1.value != nil ? 1 : 0) } }

    func add(_ item: Item, start: () -> (() -> Void)) {
        prune()
        if !entries.contains(where: { $0.value === item }) {
            entries.append(WeakBox(value: item))
        }
        if cancel == nil {
            cancel = start()
        }
    }

    func remove(_ item: Item) {
        entries.removeAll { $0.value == nil || $0.value === item }
        if entries.isEmpty {
            stop()
        }
    }

    func tick(run: ([Item]) -> Void) {
        prune()
        if entries.isEmpty {
            stop()
            return
        }
        run(entries.compactMap(\.value))
        prune()
        if entries.isEmpty {
            stop()
        }
    }

    func stop() {
        cancel?()
        cancel = nil
    }

    private func prune() {
        entries.removeAll { $0.value == nil }
    }

    deinit {
        cancel?()
    }
}
