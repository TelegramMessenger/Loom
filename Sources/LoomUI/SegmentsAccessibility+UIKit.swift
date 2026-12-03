#if os(iOS)
import LoomPlatform

extension LoomSegmentAccessibilityItem {
    override var isAccessibilityElement: Bool {
        get { isMounted }
        set { super.isAccessibilityElement = newValue }
    }

    override var accessibilityLabel: String? {
        get { title }
        set { super.accessibilityLabel = newValue }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            var traits: UIAccessibilityTraits = .button
            if isSelected { traits.insert(.selected) }
            if !isEnabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    override var accessibilityFrame: CGRect {
        get { screenFrame }
        set { super.accessibilityFrame = newValue }
    }

    override func accessibilityActivate() -> Bool { press() }
}
#endif
