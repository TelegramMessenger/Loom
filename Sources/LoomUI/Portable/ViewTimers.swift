import LoomCore

extension LoomView {
    var keepsTimers: Bool { runtime.keepsTimers }

    func endActionsOutsideAWindow() {
        runtime.endTimers { [weak self] in self?.window != nil }
        if runtime.trust < .app { runtime.cancelPendingAwaits() }
    }
}
