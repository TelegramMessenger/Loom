#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomAccessibilityScrollDirection {
    init?(_ direction: UIAccessibilityScrollDirection) {
        switch direction {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .next: self = .next
        case .previous: self = .previous
        @unknown default: return nil
        }
    }
}

extension LoomAccessibilityRole {
    var traits: UIAccessibilityTraits {
        switch self {
        case .button, .checkBox, .radioButton, .menuItem: return .button
        case .link: return .link
        case .image: return .image
        case .staticText: return .staticText
        case .levelIndicator, .progressIndicator: return .updatesFrequently
        case .tabGroup: return .tabBar
        case .slider, .group, .textField, .radioGroup: return []
        }
    }
}

extension LoomAccessibilityElement {
    convenience init(container: AnyObject) {
        self.init(accessibilityContainer: container)
    }

    private var isContainer: Bool {
        if scrollArea { return true }
        guard !isVirtualRowProxy, link == nil, let view, let element else { return false }
        return view.accessibilityRole(for: element) == .tabGroup || LoomView.hasAccessibilityChildren(role: element.style.accessibilityRole)
    }

    override var isAccessibilityElement: Bool {
        get { !isContainer && mountedRowProxy != false && info != nil }
        set { super.isAccessibilityElement = newValue }
    }

    override var accessibilityElements: [Any]? {
        get { isContainer ? childElements : nil }
        set { super.accessibilityElements = newValue }
    }

    override var accessibilityContainerType: UIAccessibilityContainerType {
        get { isContainer && !scrollArea ? .semanticGroup : .none }
        set { super.accessibilityContainerType = newValue }
    }

    override var accessibilityLabel: String? {
        get { label }
        set { super.accessibilityLabel = newValue }
    }

    override var accessibilityValue: String? {
        get {
            guard let info, !LoomView.isState(info.role) else { return nil }
            switch info.value {
            case let text as String:
                if link == nil, let element, element.style.accessibilityVerbatim,
                   element.kind != .text || element.style.accessibilityValue != .null {
                    return text
                }
                return text == label ? nil : text
            case let number as NSNumber: return NumberFormatter.localizedString(from: number, number: .decimal)
            default: return nil
            }
        }
        set { super.accessibilityValue = newValue }
    }

    override var accessibilityHint: String? {
        get { info?.help }
        set { super.accessibilityHint = newValue }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get {
            guard let info else { return super.accessibilityTraits }
            if !scrollArea, link == nil, let view, let element,
               let raw = view.resolvedAccessibilityTraitsRaw(for: element) {
                return UIAccessibilityTraits(rawValue: raw)
            }
            var traits = info.role.traits
            if allows(.step) { traits.insert(.adjustable) }
            let on = LoomView.isState(info.role) && (info.value as? NSNumber)?.boolValue == true
            if on || (isCurrentRowProxyModel && element?.style.accessibilitySelected == true) { traits.insert(.selected) }
            if !info.enabled { traits.insert(.notEnabled) }
            return traits
        }
        set { super.accessibilityTraits = newValue }
    }

    override var accessibilityFrame: CGRect {
        get { screenFrame }
        set { super.accessibilityFrame = newValue }
    }

    override func accessibilityActivate() -> Bool { allows(.press) && press() }

    override func accessibilityIncrement() { _ = view?.step(element, up: true) }

    override func accessibilityDecrement() { _ = view?.step(element, up: false) }

    override func accessibilityElementDidBecomeFocused() {
        let rowProxy = mountedRowProxy
        guard rowProxy != false else { return }
        revealFocused(rowProxy: rowProxy)
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard scrollArea, let view, let element else { return false }
        if let handler = view.accessibilityScrollHandler {
            guard let neutral = LoomAccessibilityScrollDirection(direction) else { return false }
            return handler(element, neutral)
        }
        guard direction == .up || direction == .down else { return false }
        let down = direction == .up
        guard down ? element.scrollOffset.y < element.maxScrollOffset : element.scrollOffset.y > 0 else { return false }
        scrollPage(down: down) { [weak self] _ in
            guard let self, let page = self.pageDescription else { return }
            UIAccessibility.post(notification: .pageScrolled, argument: page)
        }
        return true
    }

    private var pageDescription: String? {
        guard let view, let element else { return nil }
        let page = Self.pageHeight(element)
        let count = Int((element.maxScrollOffset / page).rounded(.up)) + 1
        let index = element.scrollOffset.y >= element.maxScrollOffset ? count : min(count, Int((element.scrollOffset.y / page).rounded()) + 1)
        return String(format: view.localizedAction("VoiceOver.Common.PageOf", "Page %d of %d"), index, count)
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            var actions = (customActions ?? []) + linkActions
            if let view, let element, view.revealSession?.element === element {
                actions += view.revealAccessibilityActions(for: element, excluding: Set(actions.map(\.name)))
            }
            if allows(.showMenu), let view {
                actions.append(UIAccessibilityCustomAction(name: view.localizedAction("VoiceOver.Common.ShowMenu", "Show Menu"), handler: { [weak self] in self?.showMenu() ?? false }))
            }
            return actions.isEmpty ? nil : actions
        }
        set { super.accessibilityCustomActions = newValue }
    }

    private var linkActions: [UIAccessibilityCustomAction] {
        guard !isContainer, let view, let element,
              let links = view.linkChildren(of: element, parent: self) as? [LoomAccessibilityElement] else { return [] }
        return links.compactMap { link in
            link.link.map { UIAccessibilityCustomAction(name: $0.text, handler: { link.press() }) }
        }
    }
}

extension LoomView {
    static var isVoiceOverRunning: Bool { UIAccessibility.isVoiceOverRunning }

    public override var accessibilityElements: [Any]? {
        get { collectAccessibilityChildren(registeringNative: nil) }
        set { super.accessibilityElements = newValue }
    }
}
#endif
