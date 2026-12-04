#if os(macOS)
import LoomPlatform

extension LoomPresentationHost {
    func hideScrollWindowFromAccessibility() { setAccessibilityHidden(true) }
}
#endif
