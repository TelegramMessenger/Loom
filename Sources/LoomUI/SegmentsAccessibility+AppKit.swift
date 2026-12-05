#if os(macOS)
import LoomPlatform

extension LoomSegmentAccessibilityItem {
    override func isAccessibilityElement() -> Bool {
        guard let view, let element else { return false }
        return index != nil && view.isMountedAccessibilityRowProxy(element)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }

    override func accessibilityLabel() -> String? { options.first(where: { $0.id == id })?.title }

    override func isAccessibilityEnabled() -> Bool { element?.style.disabled == false && isAccessibilityElement() }

    override func isAccessibilitySelected() -> Bool {
        guard let layer = element?.renderObject as? SegmentsLayer, let index else { return false }
        return layer.isAccessibilitySelected(id: id, index: index)
    }

    override func accessibilityValue() -> Any? { NSNumber(value: isAccessibilitySelected()) }

    override func accessibilityFrame() -> CGRect {
        guard let view, let element, let layer = element.renderObject as? SegmentsLayer, let index else { return .zero }
        let slots = layer.slotFrames
        guard slots.indices.contains(index) else { return .zero }
        return view.screenFrame(element, clipped: false, includesOffscreen: true, relativeRect: slots[index])
    }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), let view, let element, let index,
              let layer = element.renderObject as? SegmentsLayer else { return false }
        view.pickSegment(element, index, changed: index != layer.selectedIndex)
        return true
    }
}
#endif
