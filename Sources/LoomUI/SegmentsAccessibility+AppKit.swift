#if os(macOS)
import LoomPlatform

extension LoomSegmentAccessibilityItem {
    override func isAccessibilityElement() -> Bool { isMounted }

    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }

    override func accessibilityLabel() -> String? { title }

    override func isAccessibilityEnabled() -> Bool { isEnabled }

    override func isAccessibilitySelected() -> Bool { isSelected }

    override func accessibilityValue() -> Any? { NSNumber(value: isSelected) }

    override func accessibilityFrame() -> CGRect { screenFrame }

    override func accessibilityPerformPress() -> Bool { press() }
}
#endif
