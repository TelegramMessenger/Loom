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
            let item = accessibilityTabs[option.id] ?? LoomSegmentAccessibilityItem(id: option.id)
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

    init(id: String) {
        self.id = id
        super.init()
    }

    var options: [LoomSegmentOption] {
        guard let element else { return [] }
        return LoomSegmentOption.read(element.style.steps)
    }

    var index: Int? { options.firstIndex(where: { $0.id == id }) }
}
