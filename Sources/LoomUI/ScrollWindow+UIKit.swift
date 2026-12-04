#if os(iOS)
import LoomPlatform

extension LoomPresentationHost {
    func hideScrollWindowFromAccessibility() { accessibilityElementsHidden = true }
}
#endif
