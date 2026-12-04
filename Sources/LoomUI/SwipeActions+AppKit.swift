#if os(macOS)
import LoomPlatform

extension LoomSwipeMetrics {
    static func itemListCaptionLineHeight(_ font: LoomFont) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: font)
    }
}

extension LoomSwipeSession {
    static func leadingSafeInset(_ inset: CGFloat) -> CGFloat { 0 }
}

extension LoomView {
    func revealArmedFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
#endif
