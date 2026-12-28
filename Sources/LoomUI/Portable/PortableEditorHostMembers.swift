#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomHostAppearance {
    public static let light = LoomHostAppearance(isDark: false)
    public static let dark = LoomHostAppearance(isDark: true)

    public let isDark: Bool

    private init(isDark: Bool) { self.isDark = isDark }

    public func performAsCurrentDrawingAppearance(_ block: () -> Void) { block() }
}

public extension LoomHost {
    var appKitView: LoomHostView? { self as? LoomHostView }
}

public extension LoomView {
    var effectiveAppearance: LoomHostAppearance { theme.isDark ? .dark : .light }

    var needsDisplay: Bool {
        get { contextPaint?.isStale ?? false }
        set {
            guard newValue else { return }
            contextPaint?.invalidate()
            LoomHostMotion.requestFrame(in: window)
        }
    }
}
#endif
