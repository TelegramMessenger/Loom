#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomAccessibilityRole {
    var platformRole: NSAccessibility.Role {
        switch self {
        case .button: return .button
        case .checkBox: return .checkBox
        case .radioButton: return .radioButton
        case .staticText: return .staticText
        case .link: return .link
        case .image: return .image
        case .slider: return .slider
        case .levelIndicator: return .levelIndicator
        case .progressIndicator: return .progressIndicator
        case .group: return .group
        case .menuItem: return .menuItem
        case .tabGroup: return .tabGroup
        case .textField: return .textField
        case .radioGroup: return .radioGroup
        }
    }
}

extension LoomAccessibilityElement {
    convenience init(container _: AnyObject) {
        self.init()
    }

    override func accessibilityRole() -> NSAccessibility.Role? { scrollArea ? .scrollArea : info?.role.platformRole ?? .unknown }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityValue() -> Any? {
        if scrollArea, let element { return NSNumber(value: element.maxScrollOffset > 0 ? Double(element.scrollOffset.y / element.maxScrollOffset) : 0) }
        return info?.value
    }
    override func accessibilityHelp() -> String? { info?.help }
    override func isAccessibilityEnabled() -> Bool { info?.enabled ?? false }
    override func isAccessibilitySelected() -> Bool {
        isCurrentRowProxyModel && (element?.style.accessibilitySelected ?? super.isAccessibilitySelected())
    }

    override func accessibilityFrame() -> CGRect { screenFrame }

    func hitTestFrame() -> CGRect {
        guard mountedRowProxy != false, let view = view, let element = element, isCurrentLink(element) else { return .zero }
        return view.screenFrame(element, clipped: true, relativeRect: linkRect(in: view, element: element))
    }

    override func accessibilityChildren() -> [Any]? { childElements }

    override func setAccessibilityFocused(_ focused: Bool) {
        let rowProxy = mountedRowProxy
        guard rowProxy != false else { return }
        super.setAccessibilityFocused(focused)
        guard focused, !isDetachedVisibleRowProxy, let view = view, let element = element else { return }
        if element.kind == .textField || element.kind.isFieldInput, view.materialize(element) != nil {
            view.focus(element)
            return
        }
        revealFocused(rowProxy: rowProxy)
    }

    override func accessibilityPerformPress() -> Bool { press() }

    override func accessibilityPerformIncrement() -> Bool { view?.step(element, up: true) ?? false }
    override func accessibilityPerformDecrement() -> Bool { view?.step(element, up: false) ?? false }

    override func accessibilityPerformShowMenu() -> Bool { showMenu() }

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
        if scrollArea, view != nil, element != nil {
            if action == Self.pageUpAction { scrollPage(down: false) }
            if action == Self.pageDownAction { scrollPage(down: true) }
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

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { customActions }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard mountedRowProxy != false, view != nil, element != nil else { return false }
        switch selector {
        case #selector(accessibilityActionNames), #selector(accessibilityPerformAction(_:)):
            return scrollArea || exposesRowProxyActions
        case #selector(accessibilityPerformShowMenu):
            return allows(.showMenu)
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement):
            return allows(.step)
        case #selector(accessibilityPerformPress):
            return allows(.press)
        default:
            return super.isAccessibilitySelectorAllowed(selector)
        }
    }
}

extension LoomView {
    static var isVoiceOverRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }

    public override func accessibilityChildren() -> [Any]? {
        collectAccessibilityChildren(registeringNative: nil)
    }

    public override func accessibilityHitTest(_ point: CGPoint) -> Any? {
        guard let window else { return self }
        var nativeElements: [ObjectIdentifier: Element] = [:]
        let children = collectAccessibilityChildren { native, element in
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
                            guard let siblingAX = accessibilityNodes[ObjectIdentifier(sibling)],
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

    private func accessibilityViewportContains(_ point: CGPoint, element: Element) -> Bool {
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
            if let ax = accessibilityNodes[ObjectIdentifier(x)], ax.element === x { return ax }
            p = x.parent
        }
        return super.accessibilityFocusedUIElement
    }

    public override func isAccessibilityElement() -> Bool { false }
}
#endif
