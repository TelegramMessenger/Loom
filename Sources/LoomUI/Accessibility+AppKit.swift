#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomAccessibilityElement {
    override func accessibilityRole() -> NSAccessibility.Role? { scrollArea ? .scrollArea : info?.role ?? .unknown }
    override func accessibilityLabel() -> String? {
        let label = info?.label
        if element?.style.accessibilityRole == "staticTextValue", label?.isEmpty == true {
            return nil
        }
        return label
    }
    override func accessibilityValue() -> Any? {
        if scrollArea, let element { return NSNumber(value: element.maxScrollOffset > 0 ? Double(element.scrollOffset.y / element.maxScrollOffset) : 0) }
        return info?.value
    }
    override func accessibilityHelp() -> String? { info?.help }
    override func isAccessibilityEnabled() -> Bool { info?.enabled ?? false }
    override func isAccessibilitySelected() -> Bool {
        isCurrentRowProxyModel && (element?.style.accessibilitySelected ?? super.isAccessibilitySelected())
    }

    override func accessibilityFrame() -> NSRect {
        let rowProxy = mountedRowProxy
        guard rowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return .zero }
        let parent = accessibilityParent() as? LoomAccessibilityElement
        if isDetachedVisibleRowProxy || parent?.isDetachedVisibleRowProxy == true {
            return CGRect(origin: .zero, size: view.rect(of: element).size)
        }
        return view.screenFrame(element, clipped: rowProxy != true && !element.style.accessibilityUnclippedFrame,
                                includesOffscreen: rowProxy == true, relativeRect: linkRect(in: view, element: element))
    }

    func hitTestFrame() -> NSRect {
        guard mountedRowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return .zero }
        return view.screenFrame(element, clipped: true, relativeRect: linkRect(in: view, element: element))
    }

    override func accessibilityChildren() -> [Any]? {
        if scrollArea { return groupChildren }
        guard !isVirtualRowProxy, mountedRowProxy != false, link == nil, let view = view, let element = element else { return nil }
        if view.accessibilityRole(for: element) == .tabGroup { return view.tabGroupChildren(of: element, parent: self) }
        if LoomView.hasAccessibilityChildren(role: element.style.accessibilityRole) {
            if isDetachedVisibleRowProxy { return groupChildren }
            _ = view.accessibilityChildren()
            return view.accessibilityElements[ObjectIdentifier(element)] === self ? groupChildren : []
        }
        return view.linkChildren(of: element, parent: self)
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        let rowProxy = mountedRowProxy
        guard rowProxy != false else { return }
        super.setAccessibilityFocused(focused)
        guard focused, !isDetachedVisibleRowProxy, let view = view, let element = element else { return }
        if element.kind == .textField || element.kind.isFieldInput, view.materialize(element) != nil {
            view.focus(element)
            return
        }
        if rowProxy == true {
            if view.isOffscreenAccessibilityRowProxy(element) { view.reveal(element, allScrollAncestors: true) }
        } else {
            view.reveal(element)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return false }
        if isActionlessGroupRowProxy {
            if isVirtualRowProxy { _ = view.prepareAccessibilityRowAction(element) }
            return false
        }
        if let link = link {
            view.openLink(element, link.target)
            return true
        }
        if view.accessibilityPressAction(for: element) != nil {
            guard !element.style.disabled, view.prepareAccessibilityRowAction(element), !element.style.disabled,
                  let action = view.accessibilityPressAction(for: element) else { return false }
            view.activate(element, action: action)
            return true
        }
        if view.singleLink(element) != nil {
            guard view.prepareAccessibilityRowAction(element), let target = view.singleLink(element) else { return false }
            view.openLink(element, target)
            return true
        }
        if element.kind == .textField || element.kind.isFieldInput, view.materialize(element) != nil {
            view.focus(element)
            return true
        }
        guard view.isInteractive(element), view.prepareAccessibilityRowAction(element),
              view.isInteractive(element) else { return false }
        view.activate(element)
        return true
    }

    override func accessibilityPerformIncrement() -> Bool { view?.step(element, up: true) ?? false }
    override func accessibilityPerformDecrement() -> Bool { view?.step(element, up: false) ?? false }

    override func accessibilityPerformShowMenu() -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element else { return false }
        if isActionlessGroupRowProxy {
            return isVirtualRowProxy ? view.prepareAccessibilityRowAction(element) : !isDetachedVisibleRowProxy
        }
        return view.openMenuForAccessibility(element)
    }

    private static let scrollToVisibleAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
    private static let pageUpAction = NSAccessibility.Action(rawValue: "AXScrollUpByPage")
    private static let pageDownAction = NSAccessibility.Action(rawValue: "AXScrollDownByPage")

    private var exposesRowProxyActions: Bool {
        guard mountedRowProxy != false, link == nil, let view = view, let element = element else { return false }
        return hasRowProxyModel ? isVirtualRowProxy : view.isOffscreenAccessibilityRowProxy(element)
    }

    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(accessibilityActionNames) || selector == #selector(accessibilityPerformAction(_:)) {
            return scrollArea || exposesRowProxyActions
        }
        return super.responds(to: selector)
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        if scrollArea { return [Self.pageUpAction, Self.pageDownAction] }
        guard exposesRowProxyActions else { return [] }
        var actions: [NSAccessibility.Action] = []
        if isAccessibilitySelectorAllowed(#selector(accessibilityPerformPress)) { actions.append(.press) }
        if isAccessibilitySelectorAllowed(#selector(accessibilityPerformShowMenu)) { actions.append(.showMenu) }
        actions.append(Self.scrollToVisibleAction)
        return actions
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if scrollArea, let view, let element {
            let page = max(1, element.frame.height - 24)
            if action == Self.pageUpAction { view.scroll(element, toOffset: element.scrollOffset.y - page, animated: true) }
            if action == Self.pageDownAction { view.scroll(element, toOffset: element.scrollOffset.y + page, animated: true) }
            return
        }
        guard exposesRowProxyActions, let view = view, let element = element else { return }
        switch action {
        case Self.scrollToVisibleAction:
            view.reveal(element, allScrollAncestors: true)
        case .press:
            _ = accessibilityPerformPress()
        case .showMenu:
            _ = accessibilityPerformShowMenu()
        default:
            break
        }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard mountedRowProxy != false, link == nil, let view = view, let element = element else { return nil }
        let actions = view.moveActions(for: element) + view.sliderActions(for: element) + view.segmentActions(for: element) + view.chartActions(for: element) + view.namedActions(for: element)
        return actions.isEmpty ? nil : actions
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard mountedRowProxy != false, let view = view, let element = element else { return false }
        switch selector {
        case #selector(accessibilityActionNames), #selector(accessibilityPerformAction(_:)):
            return scrollArea || exposesRowProxyActions
        case #selector(accessibilityPerformShowMenu):
            return isActionlessGroupRowProxy || (link == nil && view.menuTarget(element) != nil)
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement):
            return link == nil && element.kind == .slider && (element.style.binding != nil || element.style.onChange != nil)
        case #selector(accessibilityPerformPress):
            guard isCurrentLink(element) else { return false }
            if link != nil || isActionlessGroupRowProxy { return true }
            if view.accessibilityPressAction(for: element) != nil { return !element.style.disabled }
            return view.singleLink(element) != nil || view.isInteractive(element)
        default:
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }
}

extension LoomView {
    public override func accessibilityChildren() -> [Any]? {
        accessibilityChildren(registeringNative: nil)
    }

    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return self }
        var nativeElements: [ObjectIdentifier: Element] = [:]
        let children = accessibilityChildren { native, element in
            nativeElements[ObjectIdentifier(native)] = element
        }
        let localPoint = convert(window.convertPoint(fromScreen: point), from: nil)

        func inlineLink(in ax: LoomAccessibilityElement) -> LoomAccessibilityElement {
            guard usesAccessibilityLinkFrames, ax.link == nil, ax.element?.kind == .text else { return ax }
            let links = ax.accessibilityChildren() as? [LoomAccessibilityElement]
            return links?.first { $0.link != nil && $0.hitTestFrame().contains(point) } ?? ax
        }

        func hit(_ children: [Any]) -> Any? {
            for child in children.reversed() {
                if let segment = child as? LoomSegmentAccessibilityItem, let element = segment.element,
                   accessibilityViewportContains(localPoint, element: element) {
                    let frame = rect(of: element)
                    let nearest = (element.renderObject as? SegmentsLayer).flatMap {
                        LoomSegmentsGeometry.nearestSlot(to: localPoint.x - frame.minX, frames: $0.slotFrames)
                    }
                    if nearest == segment.index && segment.accessibilityFrame().contains(point) { return segment }
                } else if let native = child as? NSView {
                    guard native.accessibilityFrame().contains(point),
                          let element = nativeElements[ObjectIdentifier(native)],
                          accessibilityViewportContains(localPoint, element: element) else { continue }
                    return native.accessibilityHitTest(point) ?? native
                } else if let ax = child as? LoomAccessibilityElement, let element = ax.element,
                          ax.hitTestFrame().contains(point), accessibilityViewportContains(localPoint, element: element) {
                    if let group = ax.groupChildren, let child = hit(group) { return child }
                    if ax.groupChildren == nil, accessibilityRole(for: element) == .tabGroup, element.hasSegmentsDescendant,
                       let child = hit(tabGroupChildren(of: element, parent: ax).filter { $0 is LoomSegmentAccessibilityItem }) { return child }
                    if let container = element.layoutParent, ordersHitsByDepth(container) {
                        for sibling in hitChildren(container).reversed() {
                            guard let siblingAX = accessibilityElements[ObjectIdentifier(sibling)],
                                  siblingAX.hitTestFrame().contains(point),
                                  accessibilityViewportContains(localPoint, element: sibling) else { continue }
                            return inlineLink(in: siblingAX)
                        }
                    }
                    return inlineLink(in: ax)
                }
            }
            return nil
        }
        return hit(children) ?? self
    }

    private func accessibilityViewportContains(_ point: NSPoint, element: Element) -> Bool {
        var ancestor = element.layoutParent
        while let parent = ancestor {
            if parent.kind.isScroll && !rect(of: parent).contains(point) { return false }
            ancestor = parent.layoutParent
        }
        return true
    }

    public override var accessibilityFocusedUIElement: Any? {
        guard let f = focused else { return super.accessibilityFocusedUIElement }
        if let native = nativeView(for: f) { return native }
        var p: Element? = f
        while let x = p {
            if let ax = accessibilityElements[ObjectIdentifier(x)], ax.element === x { return ax }
            p = x.parent
        }
        return super.accessibilityFocusedUIElement
    }

    public override func isAccessibilityElement() -> Bool { false }

    static var isVoiceOverRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }
}
#endif
