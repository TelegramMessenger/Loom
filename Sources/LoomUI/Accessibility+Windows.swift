#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

final class LoomAccessibleActionItem: LoomPlatformAccessibilityElement, LoomAccessible {
    let name: String
    weak var owner: LoomAccessibilityElement?
    var handler: () -> Bool

    init(_ action: LoomPlatformAccessibilityCustomAction, owner: LoomAccessibilityElement) {
        name = action.name
        handler = action.handler
        self.owner = owner
        super.init()
        setAccessibilityParent(owner)
    }

    var accessibleState: LoomAccessibleState? {
        guard let state = owner?.accessibleState else { return nil }
        return LoomAccessibleState(role: .button, traits: state.traits.intersection(.enabled).union([.presses, .reveals]), label: name, frame: state.frame)
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        switch action {
        case .press: return handler()
        case .focus, .reveal: return owner?.performAccessible(.reveal) ?? false
        default: return false
        }
    }
}

extension LoomAccessibilityElement: LoomAccessible {
    private var frame: CGRect {
        let rowProxy = mountedRowProxy
        guard rowProxy != false, let view, let element, isCurrentLink(element) else { return .zero }
        return view.screenFrame(element, clipped: rowProxy != true && !element.style.accessibilityUnclippedFrame, relativeRect: linkRect(in: view, element: element))
    }

    var hitFrame: CGRect {
        guard mountedRowProxy != false, let view, let element, isCurrentLink(element) else { return .zero }
        return view.screenFrame(element, clipped: true, relativeRect: linkRect(in: view, element: element))
    }

    private var isMounted: Bool {
        guard mountedRowProxy != false, let view, view.window != nil, let element, isCurrentLink(element) else { return false }
        var node = element
        while let parent = node.parent { node = parent }
        return node === view.runtime.root
    }

    private func takesPress(_ view: LoomView, _ element: Element) -> Bool {
        if isActionlessGroupRowProxy { return false }
        if link != nil { return true }
        if view.accessibilityPressAction(for: element) != nil { return !element.style.disabled }
        return view.singleLink(element) != nil || view.isInteractive(element)
    }

    private func isField(_ element: Element) -> Bool { element.kind == .textField || element.kind.isFieldInput }

    var accessibleState: LoomAccessibleState? {
        guard isMounted, let view, let element else { return nil }
        if scrollArea {
            var state = LoomAccessibleState(role: .scrollArea, traits: [.enabled, .scrolls, .reveals], label: element.style.accessibilityLabel, frame: frame)
            state.number = element.maxScrollOffset > 0 ? min(1, max(0, Double(element.scrollOffset.y / element.maxScrollOffset))) : 0
            state.step = element.contentSize.height > 0 ? min(1, Double(element.frame.height / element.contentSize.height)) : 1
            state.identifier = element.style.id
            return state
        }
        guard let info else { return nil }
        var state = LoomAccessibleState(role: info.role, traits: .reveals, label: info.label, frame: frame)
        state.help = info.help ?? ""
        state.identifier = link == nil ? element.style.id : ""
        if info.enabled { state.traits.insert(.enabled) }
        let presses = takesPress(view, element)
        let text = info.value as? String ?? ""
        let isOn = (info.value as? NSNumber)?.boolValue ?? false
        switch info.role {
        case .checkBox:
            state.traits.formUnion(isOn ? [.toggles, .on] : .toggles)
        case .radioButton:
            state.traits.formUnion(isOn ? [.selects, .selected] : .selects)
            if (accessibilityParent() as? LoomAccessibilityElement)?.info?.role == .tabGroup { state.role = .tab }
        case .textField:
            let field = view.textField(for: element)
            let secure = element.style.secure || !element.style.secretField.isEmpty
            state.traits.insert(.hasText)
            if isField(element), !element.style.disabled { state.traits.insert(.edits) }
            if secure { state.traits.insert(.secure) } else { state.text = field?.stringValue ?? text }
            if field != nil, !secure { state.traits.insert(.reads) }
        case .slider, .progressIndicator, .levelIndicator:
            if element.kind == .slider || element.kind == .progress {
                state.traits.insert(.hasNumber)
                state.number = element.style.value
                state.minimum = element.kind == .slider ? element.style.minValue : 0
                state.maximum = element.kind == .slider ? element.style.maxValue : 1
                if element.kind == .slider {
                    state.step = view.sliderStep(element)
                    if view.isInteractive(element), !element.style.disabled { state.traits.insert(.adjusts) }
                }
            }
            if !text.isEmpty {
                state.traits.insert(.hasText)
                state.text = text
            }
        case .radioGroup: break
        default:
            if info.role == .staticText, presses { state.role = .button }
            if !text.isEmpty, text != state.label { state.label = state.label.isEmpty ? text : "\(state.label), \(text)" }
            if presses { state.traits.insert(.presses) }
        }
        if let selected = element.style.accessibilitySelected, link == nil {
            state.traits.insert(.selects)
            if selected { state.traits.insert(.selected) }
        }
        guard link == nil else { return state }
        if view.menuTarget(element) != nil { state.traits.insert(.hasMenu) }
        if view.acceptsFirstResponder, isField(element) || view.isInteractive(element) { state.traits.insert(.focusable) }
        if view.focused === element, view.window?.isKeyWindow == true { state.traits.insert(.focused) }
        return state
    }

    var accessibleNodes: [any LoomAccessible] {
        if scrollArea { return LoomView.nodes(groupChildren) }
        guard !isVirtualRowProxy, mountedRowProxy != false, link == nil, let view, let element else { return [] }
        if view.accessibilityRole(for: element) == .tabGroup { return LoomView.nodes(view.tabGroupChildren(of: element, parent: self)) }
        if LoomView.hasAccessibilityChildren(role: element.style.accessibilityRole) { return LoomView.nodes(groupChildren) + actions(view, element) }
        if element.kind == .segments, let layer = element.renderObject as? SegmentsLayer {
            return layer.accessibilityItems(view: view, element: element, parent: self)
        }
        return links(view, element) + actions(view, element)
    }

    private func links(_ view: LoomView, _ element: Element) -> [LoomAccessibilityElement] {
        let fresh = (view.linkChildren(of: element, parent: self) ?? []).compactMap { $0 as? LoomAccessibilityElement }
        let current = accessibleLinks
        accessibleLinks = fresh.enumerated().map { index, link in
            guard current.indices.contains(index), let new = link.link, let old = current[index].link,
                  new.text == old.text, new.target == old.target, new.range == old.range, current[index].hostLink == link.hostLink else { return link }
            return current[index]
        }
        return accessibleLinks
    }

    private func actions(_ view: LoomView, _ element: Element) -> [LoomAccessibleActionItem] {
        let moves = view.reorderItem(containing: element).map { view.firstAccessible(in: $0.group) === element } == true ? view.moveActions(for: element) : []
        let segments = element.renderObject is SegmentsLayer ? [] : view.segmentActions(for: element)
        let fresh = moves + segments + view.chartActions(for: element) + view.namedActions(for: element)
        var live: [String: LoomAccessibleActionItem] = [:]
        var items: [LoomAccessibleActionItem] = []
        for action in fresh where live[action.name] == nil {
            let item = accessibleActions[action.name] ?? LoomAccessibleActionItem(action, owner: self)
            item.handler = action.handler
            live[action.name] = item
            items.append(item)
        }
        accessibleActions = live
        return items
    }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard mountedRowProxy != false, let view, let element, isCurrentLink(element) else { return false }
        switch action {
        case .press, .select: return press(view, element)
        case .focus: return focus(view, element)
        case .reveal:
            view.reveal(element, allScrollAncestors: true)
            return true
        case .showMenu: return view.openMenuForAccessibility(element)
        case .setText(let text): return set(text, view, element)
        case .setNumber(let number):
            guard element.kind == .slider else { return false }
            view.setSlider(element, max(element.style.minValue, min(element.style.maxValue, number)))
            return true
        case .scrollPages(let pages):
            view.scroll(element, toOffset: element.scrollOffset.y + CGFloat(pages) * max(1, element.frame.height - 24), animated: true)
            return true
        case .scrollTo(let fraction):
            view.scroll(element, toOffset: element.maxScrollOffset * CGFloat(fraction), animated: false)
            return true
        }
    }

    func accessibleText(_ query: LoomAccessibleTextQuery) -> LoomAccessibleTextPart? {
        guard isMounted, link == nil, let view, let element, isField(element), let field = view.textField(for: element), !field.isSecure else { return nil }
        if case .reveal = query { view.reveal(element, allScrollAncestors: true) }
        return field.accessibleText(query)
    }

    private func press(_ view: LoomView, _ element: Element) -> Bool {
        if isActionlessGroupRowProxy { return false }
        if let link {
            view.openLink(element, link.target)
            return true
        }
        if view.accessibilityPressAction(for: element) != nil {
            guard !element.style.disabled, view.prepareAccessibilityRowAction(element), let action = view.accessibilityPressAction(for: element) else { return false }
            view.activate(element, action: action)
            return true
        }
        if view.singleLink(element) != nil {
            guard view.prepareAccessibilityRowAction(element), let target = view.singleLink(element) else { return false }
            view.openLink(element, target)
            return true
        }
        if isField(element) { return focus(view, element) }
        guard view.isInteractive(element), view.prepareAccessibilityRowAction(element), view.isInteractive(element) else { return false }
        view.activate(element)
        return true
    }

    private func focus(_ view: LoomView, _ element: Element) -> Bool {
        if link == nil, view.acceptsFirstResponder, isField(element) || view.isInteractive(element) {
            view.reveal(element, allScrollAncestors: true)
            view.focus(element)
        } else {
            view.reveal(element, allScrollAncestors: true)
        }
        return true
    }

    private func set(_ text: String, _ view: LoomView, _ element: Element) -> Bool {
        guard isField(element), !element.style.disabled else { return false }
        if let field = view.textField(for: element) {
            field.replaceInput(NSRange(location: 0, length: field.inputText.utf16.count), with: text, selecting: NSRange(location: text.utf16.count, length: 0))
            return true
        }
        guard element.style.secretField.isEmpty, element.style.binding != nil else { return false }
        view.runtime.writeBinding(element, .string(text))
        return true
    }
}

extension LoomSegmentAccessibilityItem: LoomAccessible {
    var slot: CGRect? {
        guard let slots = (element?.renderObject as? SegmentsLayer)?.slotFrames, let index, slots.indices.contains(index) else { return nil }
        return slots[index]
    }

    var accessibleState: LoomAccessibleState? {
        guard let view, let element, let index, let slot, let layer = element.renderObject as? SegmentsLayer, view.isMountedAccessibilityRowProxy(element) else { return nil }
        let inTabs = (accessibilityParent() as? LoomAccessibilityElement)?.info?.role == .tabGroup
        var state = LoomAccessibleState(
            role: inTabs ? .tab : .radioButton,
            traits: [.selects, .reveals],
            label: options[index].title,
            frame: view.screenFrame(element, clipped: false, relativeRect: slot)
        )
        if !element.style.disabled { state.traits.insert(.enabled) }
        if layer.isAccessibilitySelected(id: id, index: index) { state.traits.insert(.selected) }
        return state
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard let view, let element, let index, let layer = element.renderObject as? SegmentsLayer else { return false }
        switch action {
        case .press, .select:
            guard !element.style.disabled else { return false }
            view.pickSegment(element, index, changed: index != layer.selectedIndex)
        case .focus, .reveal:
            view.reveal(element, allScrollAncestors: true)
        default:
            return false
        }
        return true
    }
}

extension LoomView: LoomAccessibleView {
    fileprivate static func nodes(_ children: [Any]?) -> [any LoomAccessible] {
        (children ?? []).flatMap { child -> [any LoomAccessible] in
            if let view = child as? LoomPlatformView { return view.nodesForAccessibility }
            return (child as? any LoomAccessible).map { [$0] } ?? []
        }
    }

    package var accessibleNodes: [any LoomAccessible] {
        Self.nodes(accessibilityChildren(registeringNative: nil))
    }

    package var accessibleFocus: (any LoomAccessible)? {
        var element = focused
        while let current = element {
            if let node = accessibilityElements[ObjectIdentifier(current)], node.element === current { return node }
            element = current.parent
        }
        return nil
    }

    package func accessibleNode(at point: CGPoint) -> (any LoomAccessible)? {
        guard let window else { return nil }
        let children = accessibilityChildren(registeringNative: nil)
        let local = convert(window.convertPoint(fromScreen: point), from: nil)

        func hit(_ children: [Any]) -> (any LoomAccessible)? {
            for child in children.reversed() {
                if let segment = child as? LoomSegmentAccessibilityItem {
                    guard let element = segment.element, let slot = segment.slot, viewportContains(local, element),
                          screenFrame(element, clipped: true, relativeRect: slot).contains(point) else { continue }
                    return segment
                }
                if let native = child as? LoomPlatformView {
                    if let node = native.nodeForAccessibility(at: point) { return node }
                    continue
                }
                guard let node = child as? LoomAccessibilityElement, let element = node.element,
                      node.hitFrame.contains(point), viewportContains(local, element) else { continue }
                if let group = node.groupChildren {
                    if let inner = hit(group) { return inner }
                } else if let inner = hit(node.accessibleNodes.filter { !($0 is LoomAccessibleActionItem) }) {
                    return inner
                }
                if let container = element.layoutParent, ordersHitsByDepth(container) {
                    for sibling in hitChildren(container).reversed() {
                        guard let other = accessibilityElements[ObjectIdentifier(sibling)], other.hitFrame.contains(point), viewportContains(local, sibling) else { continue }
                        return other
                    }
                }
                return node
            }
            return nil
        }
        return hit(children)
    }

    private func viewportContains(_ point: CGPoint, _ element: Element) -> Bool {
        var ancestor = element.layoutParent
        while let parent = ancestor {
            if parent.kind.isScroll, !rect(of: parent).contains(point) { return false }
            ancestor = parent.layoutParent
        }
        return true
    }

    fileprivate func firstAccessible(in element: Element) -> Element? {
        if element.style.hidden || element.style.accessibilityRole == "none" { return nil }
        if accessibilityRole(for: element) != nil { return element }
        for child in element.children where element.hostsChosenAlternative(child) {
            if let found = firstAccessible(in: child) { return found }
        }
        return nil
    }

    func accessibilityContentChanged(structural: Bool) {
        guard let link = window?.accessibility else { return }
        if structural { link.structureChanged() }
        link.contentChanged()
    }

    func accessibleNode(in element: Element) -> (any LoomAccessible)? {
        _ = accessibleNodes
        return firstAccessible(in: element).flatMap { accessibilityElements[ObjectIdentifier($0)] }
    }

    func accessibilityTextChanged(_ field: LoomFieldView, _ change: LoomAccessibleTextChange) {
        guard let link = window?.accessibility, link.isListening, let element = element(of: field),
              let node = accessibilityElements[ObjectIdentifier(element)] else { return }
        link.textChanged(node, change)
    }

    func accessibilityFocusChanged() {
        window?.accessibility?.focusChanged()
    }
}
#endif
