import AppKit
import LoomCore
import LoomLayoutPlans

private final class LoomSectionSlot: LoomHostFramedControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class LoomSectionSlotSource {
    weak var sections: LoomSections?
}

public final class LoomSections {
    public static let settleDuration: CFTimeInterval = LoomPaging.settleDuration

    public let view: LoomView
    public private(set) var selectedIndex: Int
    public var onSelect: ((Int) -> Void)?
    public var onPosition: ((CGFloat, Bool) -> Void)?
    public var canPage: ((NSPoint) -> Bool)?
    public var onPageDetach: ((Int) -> Void)?

    private var contents: [NSView?]
    private var stamps: [Int]
    private let hostsContent: Bool
    private var attached: Set<Int> = []
    private var order: [Int] = []
    private var renderedSlots: [String] = []
    private var parkedIndex: Int?
    private var offset: CGFloat = 0
    private var generation = 0
    private var paging = LoomPaging()
    private var monitor: Any?
    private var explicitLayoutDirection: NSUserInterfaceLayoutDirection?
    private var laidOutRightToLeft = false

    public convenience init(frame: NSRect, pages: [NSView], selected: Int = 0) {
        precondition(!pages.isEmpty)
        self.init(frame: frame, contents: pages, selected: selected, hostsContent: false)
    }

    public convenience init(frame: NSRect, count: Int, selected: Int = 0) {
        self.init(frame: frame, contents: Array(repeating: nil, count: max(1, count)), selected: selected, hostsContent: true)
    }

    private init(frame: NSRect, contents: [NSView?], selected: Int, hostsContent: Bool) {
        self.contents = contents
        self.stamps = Array(repeating: 0, count: contents.count)
        self.hostsContent = hostsContent
        self.selectedIndex = max(0, min(selected, contents.count - 1))
        let source = LoomSectionSlotSource()
        view = LoomView(document: LoomPlans.sections, frame: frame, media: { element, _ in source.sections?.slot(element.style.image) }, trust: .app)
        source.sections = self
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        view.autoresizesSubviews = false
        view.acceptsFocus = false
        view.onFrameSizeChange = { [weak self] _, _ in self?.layoutPages() }
        view.onHostLayout = { [weak self] in self?.followLayoutDirection() }
        view.onWindowWillChange = { [weak self] _ in self?.windowWillChange() }
        view.onWindowChange = { [weak self] change in
            guard case .attachment = change else { return }
            self?.windowDidChange()
        }
        view.hostHitTest = { [weak self] point, fallback in self?.hitTest(point, fallback) ?? fallback() }
        view.hostAccessibilityChildren = { [weak self] fallback in self?.accessibilityChildren() ?? fallback() }
        if hostsContent {
            view.hostAccessibilityHitTest = { [weak self] point, fallback in
                guard let self, self.view.window != nil, self.attached.count > 1 else { return fallback() }
                guard let selected = self.contents[self.selectedIndex], selected.superview === self.view,
                      selected.accessibilityFrame().contains(point) else {
                    return self.view.accessibilityHitFallback?(point) ?? self.view
                }
                return selected.accessibilityHitTest(point) ?? selected
            }
        }
        laidOutRightToLeft = rightToLeft
        attach(selectedIndex)
        LoomView.liveSections.add(self)
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    public static func hosting(_ view: NSView) -> LoomSections? {
        LoomView.liveSections.allObjects.first { $0.view === view }
    }

    public var frame: NSRect { view.frame }
    public var bounds: NSRect { view.bounds }
    public var count: Int { contents.count }

    public var userInterfaceLayoutDirection: NSUserInterfaceLayoutDirection {
        get { explicitLayoutDirection ?? (LoomView.interfaceRightToLeft ? .rightToLeft : .leftToRight) }
        set {
            explicitLayoutDirection = newValue
            view.needsLayout = true
        }
    }

    private var rightToLeft: Bool { userInterfaceLayoutDirection == .rightToLeft }

    func followLayoutDirection() {
        guard laidOutRightToLeft != rightToLeft else { return }
        laidOutRightToLeft = rightToLeft
        paging.reset()
        for i in attached { contents[i]?.layer?.removeAnimation(forKey: "position") }
        settle(to: selectedIndex, animated: false)
    }

    public func content(at index: Int) -> NSView? {
        guard contents.indices.contains(index) else { return nil }
        return contents[index]
    }

    public func setContent(_ content: NSView?, at index: Int) {
        guard hostsContent, contents.indices.contains(index) else { return }
        let previous = contents[index]
        guard previous !== content else { return }
        contents[index] = content
        stamps[index] += 1
        if let content {
            content.removeFromSuperview()
            let isAttached = attached.contains(index)
            let parked = parkedIndex == index
            content.frame = isAttached && !parked ? pageFrame(index) : NSRect(origin: .zero, size: bounds.size)
            content.alphaValue = isAttached && parked ? 0 : 1
            if isAttached, let running = previous?.layer?.animation(forKey: "position"), let layer = content.layer {
                layer.add(running, forKey: "position")
            }
        }
        if attached.contains(index) { render() }
    }

    public func isAttached(_ index: Int) -> Bool { attached.contains(index) }

    private func slotName(_ index: Int) -> String { "page:\(index):\(stamps[index])" }

    private func slot(_ name: String) -> LoomNativeControl? {
        guard let index = order.first(where: { slotName($0) == name }), let content = contents[index] else { return nil }
        return LoomSectionSlot(content)
    }

    private func render() {
        let slots = order.compactMap { contents[$0] == nil ? nil : slotName($0) }
        guard slots != renderedSlots else { return }
        renderedSlots = slots
        let mounted = Set(view.subviews.map(ObjectIdentifier.init))
        view.runtime.set("view", .record(["pages": .list(slots.map { .record(["slot": .string($0)]) })]))
        view.updateNow()
        let stack = order.compactMap { contents[$0] }.filter { $0.superview === view }
        for (position, content) in stack.enumerated() where !mounted.contains(ObjectIdentifier(content)) {
            guard let above = stack[(position + 1)...].first(where: { mounted.contains(ObjectIdentifier($0)) }) else { continue }
            view.addSubview(content, positioned: .below, relativeTo: above)
        }
    }

    private func hitTest(_ point: NSPoint, _ fallback: () -> NSView?) -> NSView? {
        guard hostsContent, let hit = fallback() else { return fallback() }
        guard let index = page(containing: hit), index != selectedIndex else { return hit }
        let local = view.superview.map { view.convert(point, from: $0) } ?? point
        if let selected = contents[selectedIndex], selected.superview === view, let inner = selected.hitTest(local) { return inner }
        return view
    }

    private func page(containing hit: NSView) -> Int? {
        var current: NSView? = hit
        while let candidate = current, candidate !== view {
            if candidate.superview === view { return order.first { contents[$0] === candidate } }
            current = candidate.superview
        }
        return nil
    }

    private func accessibilityChildren() -> [Any] {
        let shown = order.compactMap { index -> NSView? in
            guard let content = contents[index], content.superview === view, !hostsContent || index == selectedIndex else { return nil }
            return content
        }
        return NSAccessibility.unignoredChildren(from: view.subviews.filter { subview in shown.contains { $0 === subview } })
    }

    private func windowWillChange() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        let interrupted = paging.isPaging
        paging.reset()
        if interrupted { settle(to: selectedIndex, animated: false) }
    }

    private func windowDidChange() {
        guard view.window != nil, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.view.window else { return event }
            return self.handleScrollEvent(event) ? nil : event
        }
    }

    private func pageFrame(_ index: Int) -> NSRect {
        let position = CGFloat(max(-1, min(1, index - selectedIndex)))
        let x = position * bounds.width + offset
        return NSRect(x: rightToLeft ? -x : x, y: 0, width: bounds.width, height: bounds.height)
    }

    private func layoutPages() {
        for index in attached where index != parkedIndex {
            guard let content = contents[index] else { continue }
            content.alphaValue = 1
            let frame = pageFrame(index)
            if content.frame != frame { content.frame = frame }
        }
    }

    private func attach(_ index: Int, parked: Bool = false) {
        guard !attached.contains(index) else { return }
        if let content = contents[index] {
            content.frame = parked ? bounds : pageFrame(index)
            content.alphaValue = parked ? 0 : 1
        }
        attached.insert(index)
        if parked { parkedIndex = index }
        if index != selectedIndex, let selected = order.firstIndex(of: selectedIndex) {
            order.insert(index, at: selected)
        } else {
            order.append(index)
        }
        render()
    }

    private func detach(_ index: Int) {
        guard attached.contains(index) else { return }
        attached.remove(index)
        order.removeAll { $0 == index }
        if parkedIndex == index { parkedIndex = nil }
        contents[index]?.layer?.removeAnimation(forKey: "position")
        render()
        onPageDetach?(index)
    }

    public func select(_ index: Int, animated: Bool) {
        guard contents.indices.contains(index), index != selectedIndex else { return }
        paging.reset()
        catchSettle()
        for i in attached where i != selectedIndex && i != index { detach(i) }
        attach(index)
        settle(to: index, animated: animated)
    }

    private func catchSettle() {
        generation += 1
        parkedIndex = nil
        if let layer = contents[selectedIndex]?.layer, layer.animation(forKey: "position") != nil, let p = layer.presentation() {
            offset = rightToLeft ? -p.frame.minX : p.frame.minX
        }
        for i in attached { contents[i]?.layer?.removeAnimation(forKey: "position") }
        for i in attached where abs(i - selectedIndex) > 1 { detach(i) }
        layoutPages()
    }

    private static func spring(from: Any, to: Any, delegate: CAAnimationDelegate?) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: "position")
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.fromValue = from
        a.toValue = to
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        a.speed = Float(a.duration / settleDuration)
        a.delegate = delegate
        return a
    }

    private func move(_ index: Int, completion: ((Bool) -> Void)? = nil) {
        guard let content = contents[index] else { return }
        let origin = pageFrame(index).origin
        var from = content.frame.origin
        if let layer = content.layer, layer.animation(forKey: "position") != nil, let p = layer.presentation() { from = p.frame.origin }
        content.layer?.removeAnimation(forKey: "position")
        content.setFrameOrigin(origin)
        guard from != origin, let layer = content.layer else { completion?(true); return }
        let delegate = completion.map { c in LoomRevealDelegate(c) }
        layer.add(LoomSections.spring(from: NSValue(point: from), to: NSValue(point: origin), delegate: delegate), forKey: "position")
    }

    private func settle(to target: Int, animated: Bool) {
        generation += 1
        let current = generation
        parkedIndex = nil
        layoutPages()
        if target != selectedIndex {
            selectedIndex = target
            attach(target)
            onSelect?(target)
        }
        offset = 0
        onPosition?(CGFloat(target), animated)
        guard animated else {
            layoutPages()
            finishSettle()
            return
        }
        let finish: (Bool) -> Void = { [weak self] _ in
            guard let self, self.generation == current else { return }
            self.finishSettle()
        }
        CATransaction.begin()
        if contents[target] == nil { CATransaction.setCompletionBlock { finish(true) } }
        for i in attached where i != target { move(i) }
        move(target, completion: finish)
        CATransaction.commit()
    }

    private func finishSettle() {
        for i in attached where i != selectedIndex { detach(i) }
    }

    private func canBeginPaging(towards delta: CGFloat) -> Bool {
        guard let window = view.window else { return false }
        let neighbor = delta > 0 ? selectedIndex - 1 : selectedIndex + 1
        guard contents.indices.contains(neighbor) else { return false }
        let p = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(p) else { return false }
        return canPage?(p) ?? true
    }

    @discardableResult
    public func handleScrollEvent(_ event: NSEvent) -> Bool {
        let sign: CGFloat = rightToLeft ? -1 : 1
        let (consumed, step) = paging.handle(event) { canBeginPaging(towards: $0 * sign) }
        switch step {
        case .none: break
        case let .begin(delta):
            catchSettle()
            track(delta * sign)
        case let .track(delta): track(delta * sign)
        case .cancel: settle(to: selectedIndex, animated: true)
        case let .release(velocity): settle(to: LoomPaging.target(selected: selectedIndex, offset: offset, width: bounds.width, velocity: velocity * sign), animated: true)
        }
        return consumed
    }

    private func track(_ delta: CGFloat) {
        let width = bounds.width
        guard width > 0 else { return }
        offset = LoomPaging.offset(offset, adding: delta, selected: selectedIndex, count: contents.count, width: width)
        if let neighbor = LoomPaging.neighbor(of: selectedIndex, offset: offset), !attached.contains(neighbor) {
            attach(neighbor, parked: true)
            return
        }
        parkedIndex = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutPages()
        CATransaction.commit()
        onPosition?(CGFloat(selectedIndex) - offset / width, false)
    }
}
