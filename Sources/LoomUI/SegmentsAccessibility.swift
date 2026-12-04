import LoomPlatform
import LoomCore

struct LoomSegmentOption {
    let id: String
    let title: String
    let icon: String

    static func read(_ value: Value) -> [LoomSegmentOption] {
        let values: [Value] = value.asList ?? []
        return values.enumerated().map { index, option in
            if case let .record(fields) = option,
               let id = fields["id"]?.asString, let title = fields["title"]?.asString {
                return LoomSegmentOption(id: id, title: title, icon: fields["icon"]?.asString ?? "")
            }
            return LoomSegmentOption(id: String(index), title: option.text, icon: "")
        }
    }
}

extension SegmentsLayer {
    func accessibilityItems(view: LoomView, element: Element, parent: AnyObject) -> [LoomSegmentAccessibilityItem] {
        let options = LoomSegmentOption.read(element.style.steps)
        let ids = Set(options.map(\.id))
        accessibilityTabs = accessibilityTabs.filter { ids.contains($0.key) }
        return options.map { option in
            let item = accessibilityTabs[option.id] ?? LoomSegmentAccessibilityItem(id: option.id, container: parent)
            item.view = view
            item.element = element
            item.setAccessibilityParent(parent)
            accessibilityTabs[option.id] = item
            return item
        }
    }
}

final class LoomSegmentAccessibilityItem: LoomPlatformAccessibilityElement {
    let id: String
    weak var view: LoomView?
    weak var element: Element?

    init(id: String, container: AnyObject) {
        self.id = id
        #if os(iOS)
        super.init(accessibilityContainer: container)
        #else
        super.init()
        #endif
    }

    private var options: [LoomSegmentOption] {
        guard let element else { return [] }
        return LoomSegmentOption.read(element.style.steps)
    }

    var index: Int? { options.firstIndex(where: { $0.id == id }) }

    var isMounted: Bool {
        guard let view, let element else { return false }
        return index != nil && view.isMountedAccessibilityRowProxy(element)
    }

    var title: String? { options.first(where: { $0.id == id })?.title }

    var isEnabled: Bool { element?.style.disabled == false && isMounted }

    var isSelected: Bool {
        guard let layer = element?.renderObject as? SegmentsLayer, let index else { return false }
        return layer.isAccessibilitySelected(id: id, index: index)
    }

    var screenFrame: CGRect {
        guard let view, let element, let layer = element.renderObject as? SegmentsLayer, let index else { return .zero }
        let slots = layer.slotFrames
        guard slots.indices.contains(index) else { return .zero }
        return view.screenFrame(element, clipped: false, includesOffscreen: true, relativeRect: slots[index])
    }

    func press() -> Bool {
        guard isEnabled, let view, let element, let index,
              let layer = element.renderObject as? SegmentsLayer else { return false }
        view.pickSegment(element, index, changed: index != layer.selectedIndex)
        return true
    }
}
