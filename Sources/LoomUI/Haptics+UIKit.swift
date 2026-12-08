#if os(iOS)
import LoomPlatform

extension LoomSystemHapticPerformer {
    func performSystemHaptic(_ kind: LoomHapticKind, timing: LoomHapticTiming) {
        switch timing {
        case .now:
            LoomSystemHapticPerformer.play(kind)
        case .drawCompleted:
            DispatchQueue.main.async { LoomSystemHapticPerformer.play(kind) }
        }
    }

    private static func play(_ kind: LoomHapticKind) {
        switch kind {
        case .generic: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .alignment: UISelectionFeedbackGenerator().selectionChanged()
        case .levelChange: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }
}

extension LoomHaptics {
    static func appIsActive(for view: LoomView) -> Bool {
        guard let scene = view.window?.windowScene else { return true }
        return scene.activationState == .foregroundActive
    }
}
#endif
