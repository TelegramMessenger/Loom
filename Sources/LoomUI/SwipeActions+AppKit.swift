#if os(macOS)
import LoomPlatform

extension LoomSwipeMetrics {
    static func itemListCaptionLineHeight(_ font: LoomFont) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font)
    }
}

extension LoomView {
    func revealArmedFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
#endif
