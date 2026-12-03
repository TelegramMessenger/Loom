#if os(iOS)
import LoomPlatform

extension LoomView {
    func revealArmedFeedback() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
#endif
