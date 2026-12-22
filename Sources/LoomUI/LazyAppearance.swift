import AppKit
import LoomCore

typealias LoomLazyAppearances = LoomLazyAppearanceCoordinator

extension LoomView {
    var activeLazyAppearances: LoomLazyAppearances? {
        if let existing = lazyAppearances, existing.runtime === runtime { return existing.enabled ? existing : nil }
        let created = LoomLazyAppearances(runtime: runtime)
        lazyAppearances = created
        return created.enabled ? created : nil
    }

    func scheduleLazyAppearances() {
        guard let tracker = activeLazyAppearances, tracker.requestSchedule() else { return }
        DispatchQueue.main.async { [weak self, weak tracker] in
            tracker?.finishSchedule()
            self?.flushLazyAppearances()
        }
    }

    func flushLazyAppearances() {
        guard let tracker = activeLazyAppearances else { return }
        tracker.flush(updating: updating, engine: layoutEngine) {
            update(force: false)
        }
    }
}
