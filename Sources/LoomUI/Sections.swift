import LoomPlatform

public final class LoomSectionView: LoomPlatformView {
    public static let settleDuration: CFTimeInterval = LoomPaging.settleDuration

    public private(set) var pages: [LoomPlatformView]
    public private(set) var selectedIndex: Int
    public var onSelect: ((Int) -> Void)?
    public var onPosition: ((CGFloat, Bool) -> Void)?
    public var canPage: ((CGPoint) -> Bool)?

    private var attached: Set<Int> = []
    private var parkedIndex: Int?
    private var offset: CGFloat = 0
    private var generation = 0
    private var paging = LoomPaging()
    #if os(macOS)
    var monitor: Any?
    #else
    var pagingPan: UIPanGestureRecognizer?
    var pagingStart = CGPoint.zero
    #endif

    public init(frame: CGRect, pages: [LoomPlatformView], selected: Int = 0) {
        precondition(!pages.isEmpty)
        self.pages = pages
        self.selectedIndex = max(0, min(selected, pages.count - 1))
        super.init(frame: frame)
        wantsLayer = true
        attach(selectedIndex)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        removeScrollMonitor()
    }

    func windowWillChange(to newWindow: LoomWindow?) {
        removeScrollMonitor()
        if newWindow == nil { paging.reset() }
    }

    private func pageFrame(_ index: Int) -> CGRect {
        let position = CGFloat(max(-1, min(1, index - selectedIndex)))
        return CGRect(x: position * bounds.width + offset, y: 0, width: bounds.width, height: bounds.height)
    }

    func layoutPages() {
        for index in attached where index != parkedIndex {
            let view = pages[index]
            view.alphaValue = 1
            let frame = pageFrame(index)
            if view.frame != frame { view.frame = frame }
        }
    }

    private func attach(_ index: Int, parked: Bool = false) {
        guard !attached.contains(index) else { return }
        let view = pages[index]
        view.frame = parked ? bounds : pageFrame(index)
        view.alphaValue = parked ? 0 : 1
        attached.insert(index)
        if parked { parkedIndex = index }
        let selected = pages[selectedIndex]
        if index != selectedIndex, selected.superview === self {
            addSubview(view, positioned: .below, relativeTo: selected)
        } else {
            addSubview(view)
        }
    }

    private func detach(_ index: Int) {
        guard attached.contains(index) else { return }
        attached.remove(index)
        if parkedIndex == index { parkedIndex = nil }
        let view = pages[index]
        view.backingLayer?.removeAnimation(forKey: "position")
        view.removeFromSuperview()
    }

    public func select(_ index: Int, animated: Bool) {
        guard pages.indices.contains(index), index != selectedIndex else { return }
        paging.reset()
        catchSettle()
        for i in attached where i != selectedIndex && i != index { detach(i) }
        attach(index)
        settle(to: index, animated: animated)
    }

    private func catchSettle() {
        generation += 1
        parkedIndex = nil
        if let layer = pages[selectedIndex].backingLayer, layer.animation(forKey: "position") != nil, let p = layer.presentation() {
            offset = p.frame.minX
        }
        for i in attached { pages[i].backingLayer?.removeAnimation(forKey: "position") }
        for i in attached where abs(i - selectedIndex) > 1 { detach(i) }
        layoutPages()
    }

    private func move(_ view: LoomPlatformView, to origin: CGPoint, completion: ((Bool) -> Void)? = nil) {
        var from = view.frame.origin
        if let layer = view.backingLayer, layer.animation(forKey: "position") != nil, let p = layer.presentation() { from = p.frame.origin }
        view.backingLayer?.removeAnimation(forKey: "position")
        view.setFrameOrigin(origin)
        guard from != origin, let layer = view.backingLayer else { completion?(true); return }
        let delegate = completion.map { c in LoomRevealDelegate(c) }
        layer.add(LoomNavigationView.spring("position", from: NSValue(point: layer.position(of: CGRect(origin: from, size: view.frame.size))), to: NSValue(point: layer.position(of: view.frame)), duration: LoomSectionView.settleDuration, delegate: delegate), forKey: "position")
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
        CATransaction.begin()
        for i in attached where i != target { move(pages[i], to: pageFrame(i).origin) }
        move(pages[target], to: pageFrame(target).origin) { [weak self] _ in
            guard let self, self.generation == current else { return }
            self.finishSettle()
        }
        CATransaction.commit()
    }

    private func finishSettle() {
        for i in attached where i != selectedIndex { detach(i) }
    }

    private func canBeginPaging(towards delta: CGFloat, event: LoomInputEvent) -> Bool {
        guard let window else { return false }
        return canBeginPaging(towards: delta, at: pagingLocation(of: event, in: window))
    }

    func canBeginPaging(towards delta: CGFloat, at p: CGPoint) -> Bool {
        let neighbor = delta > 0 ? selectedIndex - 1 : selectedIndex + 1
        guard pages.indices.contains(neighbor) else { return false }
        guard bounds.contains(p) else { return false }
        return canPage?(p) ?? true
    }

    @discardableResult
    public func handleScrollEvent(_ event: LoomInputEvent) -> Bool {
        let (consumed, step) = paging.handle(event) { canBeginPaging(towards: $0, event: event) }
        switch step {
        case .none: break
        case let .begin(delta):
            catchSettle()
            track(delta)
        case let .track(delta): track(delta)
        case .cancel: settle(to: selectedIndex, animated: true)
        case let .release(velocity): settle(to: LoomPaging.target(selected: selectedIndex, offset: offset, width: bounds.width, velocity: velocity), animated: true)
        }
        return consumed
    }

    private func track(_ delta: CGFloat) {
        let width = bounds.width
        guard width > 0 else { return }
        offset = LoomPaging.offset(offset, adding: delta, selected: selectedIndex, count: pages.count, width: width)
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
