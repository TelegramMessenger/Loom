import LoomPlatform

public final class LoomNavigationView: LoomPlatformView {
    public struct Style {
        public var cornerRadius: CGFloat
        public var backdrop: LoomCGColor?
        public var duration: CFTimeInterval
        public var fullSlide: Bool
        public var leadingInset: CGFloat
        public var trailingInset: CGFloat

        public init(cornerRadius: CGFloat = 20, backdrop: LoomCGColor? = nil, duration: CFTimeInterval = 0.4, fullSlide: Bool = false, leadingInset: CGFloat = 0, trailingInset: CGFloat = 0) {
            self.cornerRadius = cornerRadius
            self.backdrop = backdrop
            self.duration = duration
            self.fullSlide = fullSlide
            self.leadingInset = leadingInset
            self.trailingInset = trailingInset
        }
    }

    final class Page: LoomPlatformView {
        let content: LoomPlatformView
        let backdrop: LoomPlatformView
        let clip: LoomPlatformView
        let fullSlide: Bool

        init(content: LoomPlatformView, frame: CGRect, style: Style, fullSlide: Bool) {
            self.content = content
            self.fullSlide = fullSlide
            backdrop = PageLayerView(frame: CGRect(origin: .zero, size: frame.size))
            clip = PageLayerView(frame: CGRect(origin: .zero, size: frame.size))
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            backdrop.wantsLayer = true
            backdrop.layer?.backgroundColor = style.backdrop
            clip.wantsLayer = true
            clip.layer?.cornerRadius = style.cornerRadius
            clip.layer?.masksToBounds = style.cornerRadius > 0
            if #available(macOS 10.15, *) { clip.layer?.cornerCurve = .continuous }
            addSubview(backdrop)
            addSubview(clip)
            content.frame = clip.bounds
            clip.addSubview(content)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func resizeSubviews(withOldSize oldSize: CGSize) {
            layoutBackdrop()
            clip.frame = bounds
            content.frame = clip.bounds
        }

        override func setFrameOrigin(_ newOrigin: CGPoint) {
            let changed = newOrigin.y != frame.minY
            super.setFrameOrigin(newOrigin)
            if changed { layoutBackdrop() }
        }

        func layoutBackdrop() {
            let top = max(0, frame.minY)
            let rect = CGRect(x: 0, y: -top, width: bounds.width, height: bounds.height + top)
            if backdrop.frame != rect { backdrop.frame = rect }
        }

        var isMoving: Bool { layer?.animation(forKey: LoomNavigationView.positionKey) != nil }

        var presentedX: CGFloat {
            if isMoving, let layer { return LoomPresented.frame(layer).minX }
            return frame.minX
        }
    }

    struct Swipe {
        var delta: CGFloat
        var started: Bool
    }

    static let positionKey = "position"

    static func spring(_ keyPath: String, from: Any, to: Any, duration: CFTimeInterval, delegate: LoomCAAnimationDelegate? = nil) -> LoomCASpringAnimation {
        let a = LoomCASpringAnimation(keyPath: keyPath)
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.initialVelocity = 0
        a.duration = 0.5
        a.timingFunction = LoomCAMediaTimingFunction(name: .linear)
        a.fromValue = from
        a.toValue = to
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        a.speed = Float(a.duration / duration)
        a.delegate = delegate
        return a
    }
    static let opacityKey = "opacity"

    public var style: Style
    public var interactivePop = true
    public var shouldBeginSwipe: ((CGPoint) -> Bool)?
    public var onTopChange: ((LoomPlatformView) -> Void)?
    public var onPopped: ((LoomPlatformView) -> Void)?

    public enum HeaderSlot: Int, CaseIterable {
        case call
        case header
        case additional
    }

    final class Header {
        let view: LoomPlatformView
        let height: CGFloat
        var realHeight: CGFloat

        init(view: LoomPlatformView, height: CGFloat, realHeight: CGFloat) {
            self.view = view
            self.height = height
            self.realHeight = realHeight
        }
    }

    static let headerDuration: CFTimeInterval = 0.2

    var headers: [HeaderSlot: Header] = [:]
    public var onHeaderOverflow: ((CGFloat) -> Void)?
    public private(set) var headerOverflow: CGFloat = 0
    public var headerInset: CGFloat { headers.values.reduce(0) { $0 + $1.height } }

    private(set) var pageViews: [Page] = []
    var swipe: Swipe?
    var monitor: Any?
    var moving = 0

    public var pages: [LoomPlatformView] { pageViews.map(\.content) }
    public var top: LoomPlatformView? { pageViews.last?.content }
    public var isAnimating: Bool { moving > 0 }

    public init(frame: CGRect, root: LoomPlatformView, style: Style = Style()) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        let page = Page(content: root, frame: bounds, style: style, fullSlide: style.fullSlide)
        pageViews = [page]
        addSubview(page)
    }

    required init?(coder: NSCoder) { nil }

    #if os(Windows)
    public override func viewWillMove(toWindow newWindow: LoomWindow?) {
        super.viewWillMove(toWindow: newWindow)
        removeSwipeMonitor()
        if newWindow == nil, swipe != nil { endInteractivePop(commit: false, animated: false) }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, monitor == nil else { return }
        monitor = LoomInputEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleSwipeEvent(event)
            return event
        }
    }

    public override func resizeSubviews(withOldSize oldSize: CGSize) {
        layoutPages()
    }
    #endif

    deinit {
        removeSwipeMonitor()
    }

    func pageRect(x: CGFloat = 0) -> CGRect {
        let inset = headerInset
        return CGRect(x: x, y: inset, width: bounds.width, height: max(0, bounds.height - inset))
    }

    private var lowestHeader: LoomPlatformView? {
        for slot in [HeaderSlot.additional, .header, .call] { if let h = headers[slot] { return h.view } }
        return nil
    }

    private func addPage(_ page: Page) {
        if let lowest = lowestHeader { addSubview(page, positioned: .below, relativeTo: lowest) } else { addSubview(page) }
    }

    private var headerX: CGFloat { style.leadingInset }
    private var headerWidth: CGFloat { max(0, bounds.width - style.leadingInset - style.trailingInset) }

    public func setHeader(_ view: LoomPlatformView?, slot: HeaderSlot, height: CGFloat, realHeight: CGFloat? = nil, animated: Bool = true) {
        if let old = headers[slot] {
            if let view, old.view === view { return }
            headers[slot] = nil
            if view == nil {
                if animated {
                    let leaving = old.view
                    LoomNavigationView.animateFrame(leaving, to: CGRect(x: headerX, y: -old.realHeight, width: leaving.frame.width, height: leaving.frame.height)) { [weak self, weak leaving] in
                        guard let leaving, self?.headers.values.contains(where: { $0.view === leaving }) != true else { return }
                        leaving.removeFromSuperview()
                    }
                } else {
                    old.view.removeFromSuperview()
                }
            } else {
                old.view.removeFromSuperview()
            }
        }
        if let view {
            let real = max(0, realHeight ?? height)
            let header = Header(view: view, height: height, realHeight: real)
            view.frame = CGRect(x: headerX, y: -real, width: headerWidth, height: real)
            headers[slot] = header
            var above: LoomPlatformView?
            for s in HeaderSlot.allCases where s.rawValue < slot.rawValue { if let h = headers[s] { above = h.view } }
            if let above { addSubview(view, positioned: .below, relativeTo: above) } else { addSubview(view) }
        }
        layoutHeaders(animated: animated)
        layoutTopPage(animated: animated)
    }

    public func setHeaderRealHeight(_ realHeight: CGFloat, slot: HeaderSlot, animated: Bool = true) {
        guard let header = headers[slot] else { return }
        let real = max(0, realHeight)
        guard header.realHeight != real else { return }
        header.realHeight = real
        layoutHeaders(animated: animated)
    }

    func layoutHeaders(animated: Bool) {
        var reserved: CGFloat = 0
        var bottom: CGFloat = 0
        for slot in HeaderSlot.allCases {
            guard let h = headers[slot] else { continue }
            let top = max(reserved, bottom)
            let frame = CGRect(x: headerX, y: top, width: headerWidth, height: h.realHeight)
            if animated { LoomNavigationView.animateFrame(h.view, to: frame) } else { h.view.frame = frame }
            bottom = top + h.realHeight
            reserved += h.height
        }
        let overflow = max(0, bottom - reserved)
        if overflow != headerOverflow {
            headerOverflow = overflow
            onHeaderOverflow?(overflow)
        }
    }

    private func layoutTopPage(animated: Bool) {
        guard let top = pageViews.last, top.superview === self else { return }
        var frame = pageRect(x: top.frame.minX)
        if top.isMoving { frame.origin.x = top.frame.minX }
        if animated { LoomNavigationView.animatePageFrame(top, to: frame) } else { top.frame = frame }
    }

    static func animateFrame(_ view: LoomPlatformView, to frame: CGRect, sizeAnimated: Bool = false, completion: (() -> Void)? = nil) {
        guard let layer = view.layer, view.frame != frame else {
            view.frame = frame
            completion?()
            return
        }
        let fromPosition = LoomPresented.position(layer)
        let fromBounds = LoomPresented.bounds(layer)
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        if let completion { LoomCATransaction.setCompletionBlock(completion) }
        view.frame = frame
        if !sizeAnimated, fromBounds.size != layer.bounds.size {
            let anchor = layer.anchorPoint
            let shifted = CGPoint(x: fromPosition.x + (layer.bounds.width - fromBounds.width) * anchor.x, y: fromPosition.y + (layer.bounds.height - fromBounds.height) * anchor.y)
            animate(layer, fromPosition: shifted, fromBounds: layer.bounds)
        } else {
            animate(layer, fromPosition: fromPosition, fromBounds: fromBounds)
        }
        LoomCATransaction.commit()
    }

    static func animate(_ layer: LoomCALayer, fromPosition: CGPoint, fromBounds: CGRect) {
        let timing = LoomCAMediaTimingFunction(name: .easeOut)
        if fromPosition != layer.position {
            let a = LoomCABasicAnimation(keyPath: "position")
            a.fromValue = NSValue(point: fromPosition)
            a.toValue = NSValue(point: layer.position)
            a.duration = headerDuration
            a.timingFunction = timing
            layer.add(a, forKey: "loom.header.position")
        }
        if fromBounds.size != layer.bounds.size {
            let a = LoomCABasicAnimation(keyPath: "bounds")
            a.fromValue = NSValue(rect: fromBounds)
            a.toValue = NSValue(rect: layer.bounds)
            a.duration = headerDuration
            a.timingFunction = timing
            layer.add(a, forKey: "loom.header.bounds")
        }
    }

    static func animatePageFrame(_ page: Page, to frame: CGRect) {
        guard page.frame != frame else { return }
        let layers = [page.layer, page.backdrop.layer, page.clip.layer].compactMap { $0 }
        let from = layers.map { (LoomPresented.position($0), LoomPresented.bounds($0)) }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        page.frame = frame
        for (l, f) in zip(layers, from) { animate(l, fromPosition: f.0, fromBounds: f.1) }
        LoomCATransaction.commit()
    }

    private var slideWidth: CGFloat { bounds.width - style.leadingInset - style.trailingInset }

    private func parkedX(_ fullSlide: Bool) -> CGFloat {
        fullSlide ? -slideWidth : -round(slideWidth / 3)
    }

    private var duration: CFTimeInterval {
        let ratio = Double(max(CGFloat(0), style.leadingInset) / max(CGFloat(1), bounds.width))
        return style.duration * (1 + ratio)
    }

    private func attach(_ page: Page, below: Page?, above: Page?) -> Bool {
        guard page.superview !== self else { return false }
        page.layer?.opacity = 0
        if let below { addSubview(page, positioned: .below, relativeTo: below) }
        else if let above { addSubview(page, positioned: .above, relativeTo: above) }
        else { addPage(page) }
        return true
    }

    private func move(_ page: Page, to x: CGFloat, duration: CFTimeInterval, completion: @escaping (Bool) -> Void) {
        let from = page.presentedX
        page.layer?.removeAnimation(forKey: LoomNavigationView.positionKey)
        page.setFrameOrigin(CGPoint(x: x, y: page.frame.minY))
        guard from != x, let layer = page.layer else {
            completion(true)
            return
        }
        moving += 1
        let delegate = LoomRevealDelegate { [weak self] finished in
            self?.moving -= 1
            completion(finished)
        }
        let a = LoomNavigationView.spring("position", from: NSValue(point: CGPoint(x: from, y: page.frame.minY)), to: NSValue(point: CGPoint(x: x, y: page.frame.minY)), duration: duration, delegate: delegate)
        layer.add(a, forKey: LoomNavigationView.positionKey)
    }

    private func fade(_ view: LoomPlatformView, to value: Float, duration: CFTimeInterval) {
        guard let layer = view.layer else { return }
        var from = layer.opacity
        if layer.animation(forKey: LoomNavigationView.opacityKey) != nil { from = LoomPresented.opacity(layer) }
        layer.removeAnimation(forKey: LoomNavigationView.opacityKey)
        layer.opacity = value
        guard from != value else { return }
        layer.add(LoomNavigationView.spring("opacity", from: from, to: value, duration: duration), forKey: LoomNavigationView.opacityKey)
    }

    public func push(_ content: LoomPlatformView, animated: Bool = true, fullSlide: Bool? = nil) {
        if swipe != nil { endInteractivePop(commit: false, animated: false) }
        let previous = pageViews.last
        let page = Page(content: content, frame: pageRect(), style: style, fullSlide: fullSlide ?? style.fullSlide)
        pageViews.append(page)
        guard animated, let previous else {
            previous?.removeFromSuperview()
            addPage(page)
            onTopChange?(content)
            return
        }
        let d = duration
        let pto = parkedX(page.fullSlide)
        page.setFrameOrigin(CGPoint(x: bounds.width, y: headerInset))
        page.backdrop.layer?.opacity = 0
        previous.backdrop.layer?.opacity = 1
        let attached = attach(page, below: nil, above: previous)
        if attached { LoomCATransaction.flush() }
        LoomCATransaction.begin()
        if attached { page.layer?.opacity = 1 }
        fade(page.backdrop, to: 1, duration: d / 3)
        move(previous, to: pto, duration: d) { [weak self, weak previous] _ in
            guard let self, let previous, self.pageViews.last !== previous else { return }
            previous.removeFromSuperview()
        }
        move(page, to: 0, duration: d) { _ in }
        LoomCATransaction.commit()
        onTopChange?(content)
    }

    @discardableResult
    public func pop(animated: Bool = true) -> LoomPlatformView? {
        pop(animated: animated, interactive: false)
    }

    public func popToRoot(animated: Bool = true) {
        guard pageViews.count > 1 else { return }
        let middle = pageViews[1..<pageViews.count - 1]
        pageViews.removeSubrange(1..<pageViews.count - 1)
        for page in middle {
            page.removeFromSuperview()
            onPopped?(page.content)
        }
        pop(animated: animated)
    }

    private func pop(animated: Bool, interactive: Bool) -> LoomPlatformView? {
        guard pageViews.count > 1 else { return nil }
        let leaving = pageViews.removeLast()
        let revealed = pageViews[pageViews.count - 1]
        guard animated else {
            leaving.removeFromSuperview()
            revealed.layer?.removeAllAnimations()
            revealed.frame = pageRect()
            revealed.backdrop.layer?.opacity = 1
            if revealed.superview !== self { addPage(revealed) }
            onTopChange?(revealed.content)
            onPopped?(leaving.content)
            return leaving.content
        }
        let d = duration
        let nfrom = interactive ? revealed.presentedX : parkedX(leaving.fullSlide)
        if !interactive {
            revealed.backdrop.layer?.opacity = 1
            leaving.backdrop.layer?.opacity = 1
        }
        if revealed.superview !== self || !interactive {
            revealed.layer?.removeAnimation(forKey: LoomNavigationView.positionKey)
            revealed.frame = pageRect(x: nfrom)
        }
        let attached = attach(revealed, below: leaving, above: nil)
        if attached { LoomCATransaction.flush() }
        LoomCATransaction.begin()
        if attached { revealed.layer?.opacity = 1 }
        move(leaving, to: bounds.width, duration: d) { [weak self, weak leaving] _ in
            guard let leaving else { return }
            leaving.removeFromSuperview()
            self?.onPopped?(leaving.content)
        }
        move(revealed, to: 0, duration: d) { _ in }
        fade(leaving.backdrop, to: 0, duration: d / 3)
        LoomCATransaction.commit()
        onTopChange?(revealed.content)
        return leaving.content
    }

    @discardableResult
    public func beginInteractivePop() -> Bool {
        guard interactivePop, swipe == nil, pageViews.count > 1, let top = pageViews.last, !top.isMoving else { return false }
        let previous = pageViews[pageViews.count - 2]
        previous.layer?.removeAllAnimations()
        previous.frame = pageRect(x: top.fullSlide ? -bounds.width : 0)
        if previous.superview !== self { addSubview(previous, positioned: .below, relativeTo: top) }
        swipe = Swipe(delta: 0, started: false)
        return true
    }

    @discardableResult
    public func updateInteractivePop(delta: CGFloat) -> CGFloat {
        guard swipe != nil, pageViews.count > 1, let top = pageViews.last else { return 0 }
        let previous = pageViews[pageViews.count - 2]
        let x = min(max(0, delta), bounds.width)
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        top.layer?.removeAnimation(forKey: LoomNavigationView.positionKey)
        top.setFrameOrigin(CGPoint(x: x, y: top.frame.minY))
        let divisor: CGFloat = top.fullSlide ? 1 : 3
        previous.layer?.removeAnimation(forKey: LoomNavigationView.positionKey)
        previous.setFrameOrigin(CGPoint(x: min(parkedX(top.fullSlide) + max(delta, 0) / divisor, 0), y: previous.frame.minY))
        let progress = min(1, max(0, delta / max(1, bounds.width)))
        top.layer?.opacity = Float(1 - min(1, progress * (top.fullSlide ? 1 : 2)))
        LoomCATransaction.commit()
        swipe?.delta = x
        return x
    }

    public func endInteractivePop(commit: Bool? = nil, animated: Bool = true) {
        guard let current = swipe, pageViews.count > 1, let top = pageViews.last else {
            swipe = nil
            return
        }
        swipe = nil
        if commit ?? (abs(current.delta) > bounds.width / 4) {
            _ = pop(animated: true, interactive: true)
            return
        }
        let previous = pageViews[pageViews.count - 2]
        let d = duration
        guard animated else {
            top.layer?.removeAllAnimations()
            top.layer?.opacity = 1
            top.setFrameOrigin(pageRect().origin)
            previous.removeFromSuperview()
            return
        }
        LoomCATransaction.begin()
        move(top, to: 0, duration: d) { _ in }
        fade(top, to: 1, duration: d / 2)
        move(previous, to: parkedX(top.fullSlide), duration: d) { [weak self, weak previous] finished in
            guard finished, let self, let previous, self.pageViews.last !== previous, self.swipe == nil else { return }
            previous.removeFromSuperview()
        }
        LoomCATransaction.commit()
    }

    public static var scrollInverted: () -> Bool = { true }

    public static var isScrollInverted: Bool { scrollInverted() }
}
