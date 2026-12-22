import AppKit
import LoomCore

struct LoomSegmentOption {
    let id: String
    let title: String
    let icons: [String]

    static func read(_ value: Value) -> [LoomSegmentOption] {
        let values: [Value] = value.asList ?? []
        return values.enumerated().map { index, option in
            if case let .record(fields) = option,
               let id = fields["id"]?.asString, let title = fields["title"]?.asString {
                return LoomSegmentOption(id: id, title: title, icons: icons(fields))
            }
            return LoomSegmentOption(id: String(index), title: option.text, icons: [])
        }
    }

    private static func icons(_ fields: LoomRecord) -> [String] {
        if let list = fields["icons"]?.asList {
            return list.compactMap { $0.asString }.filter { !$0.isEmpty }
        }
        guard let icon = fields["icon"]?.asString, !icon.isEmpty else { return [] }
        return [icon]
    }
}

extension SegmentsLayer {
    func accessibilityItems(view: LoomView, element: Element, parent: AnyObject) -> [LoomSegmentAccessibilityItem] {
        let options = LoomSegmentOption.read(element.style.steps)
        let ids = Set(options.map(\.id))
        accessibilityTabs = accessibilityTabs.filter { ids.contains($0.key) }
        return options.map { option in
            let item = accessibilityTabs[option.id] ?? LoomSegmentAccessibilityItem(id: option.id)
            item.view = view
            item.element = element
            item.setAccessibilityParent(parent)
            accessibilityTabs[option.id] = item
            return item
        }
    }
}

final class LoomSegmentAccessibilityItem: NSAccessibilityElement {
    let id: String
    weak var view: LoomView?
    weak var element: Element?

    init(id: String) {
        self.id = id
        super.init()
    }

    private var options: [LoomSegmentOption] {
        guard let element else { return [] }
        return LoomSegmentOption.read(element.style.steps)
    }

    var index: Int? { options.firstIndex(where: { $0.id == id }) }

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

    override func accessibilityFrame() -> NSRect {
        guard let view, let element, let layer = element.renderObject as? SegmentsLayer, let index else { return .zero }
        let slots = layer.slotFrames
        guard slots.indices.contains(index) else { return .zero }
        return view.screenFrame(element, clipped: false, includesOffscreen: true, relativeRect: slots[index])
    }

    override func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), let view, let element, !view.isBusy(element), let index,
              let layer = element.renderObject as? SegmentsLayer else { return false }
        view.pickSegment(element, index, changed: index != layer.selectedIndex)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard isAccessibilityEnabled(), let view, let element, let index else { return false }
        return view.openSegmentMenu(element, index: index)
    }
}

extension LoomView {
    func openSegmentMenu(_ element: Element, index: Int) -> Bool {
        guard let target = menuTarget(element), let window, let layer = element.renderObject as? SegmentsLayer else { return false }
        let slots = layer.slotFrames
        guard slots.indices.contains(index) else { return false }
        let center = content.convert(CGPoint(x: slots[index].midX, y: slots[index].midY), from: layer)
        let location = convert(center, to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        return openMenu(target, event: event)
    }
}
