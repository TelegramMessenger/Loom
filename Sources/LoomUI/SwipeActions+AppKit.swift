#if os(macOS)
import LoomPlatform

extension LoomView {
    func revealArmedFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
#endif
