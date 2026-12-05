#if os(macOS)
import LoomPlatform

public extension LoomSplitViewDelegate {
    func splitResizeCursor(at point: NSPoint) -> NSCursor? { nil }
}

extension LoomSplitBackdrop {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = false }
        guard pressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

extension LoomSplitView {
    struct WeakLiveResizeView {
        weak var view: LoomView?
    }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(CGSize(width: Swift.max(0, newSize.width), height: Swift.max(0, newSize.height)))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isAnimating {
            LoomSplitTicker.shared.refresh()
        }
    }

    public override func layout() {
        super.layout()
        updateState(mainWidth: frame.width - fixedWidth(collapsed: false))
        if forceNotice {
            forceNotice = false
            delegate?.splitViewDidNeedSwapToLayout(state: state)
        }

        var width = frame.width
        let fullWidth = width
        let height = frame.height
        let count = entries.count
        let sidebarIndex = handleActive ? entries.dropLast().firstIndex { entry in
            guard let pane = entry.pane else { return false }
            return !isFixed(pane)
        } : nil
        let accessory = sidebarAccessory
        let accessoryPane = accessory?.pane
        let accessoryWidth = Swift.min(Swift.max(0, width), self.accessoryWidth(collapsed: state == .minimisize))
        let accessoryOnRight = accessory?.side.isRight(in: userInterfaceLayoutDirection) ?? false
        let sidebarOnRight = sidebarIndex != nil && sidebarSide == .trailing
        let reserveAccessoryOnRight = sidebarOnRight || (sidebarIndex == nil && accessoryOnRight)
        if reserveAccessoryOnRight {
            width -= accessoryWidth
        }
        var accessoryX = reserveAccessoryOnRight ? width : 0
        var sidebarEdge: CGFloat?
        var x: CGFloat = 0
        var reserved: CGFloat = 0
        var overlayActive = false
        inLayout = true
        lastLayoutPane = nil
        defer { inLayout = false }

        for index in 0 ..< count {
            guard index < entries.count, let pane = entries[index].pane else { continue }
            if pane === accessoryPane {
                if !reserveAccessoryOnRight {
                    accessoryX = x
                    x += accessoryWidth
                }
                continue
            }
            let proportion = entries[index].proportion
            let isLast = index == count - 1
            var paneMin = proportion.min
            if proportion.max == .greatestFiniteMagnitude && !isLast {
                var rest: CGFloat = 0
                for next in entries[(index + 1)...] where next.pane != nil {
                    rest += next.proportion.min
                }
                paneMin = width - x - rest
            }
            if !isLast, state != .minimisize {
                let available = accessoryPane != nil && index == sidebarIndex ? width - x : width
                paneMin = Swift.min(paneMin, available - 350)
            }
            if isLast {
                lastPaneAvailableWidth = width - x
                overlayActive = !trailingSuspended && trailingOverlayWhenNarrow && (trailingPane != nil || trailingHiding != nil) && lastPaneAvailableWidth < trailingWidth + trailingMinimumLeadingWidth
                let target: CGFloat
                if trailingPane == nil || trailingSuspended {
                    target = 0
                } else if overlayActive {
                    target = trailingContentWidth(available: lastPaneAvailableWidth, overlay: true)
                } else {
                    target = trailingReservedWidth(available: lastPaneAvailableWidth)
                }
                updateTrailingShown(target: target)
                reserved = trailingShown
                paneMin = width - x - (overlayActive ? 0 : reserved)
            }
            let paneWidth = Swift.max(0, Swift.min(width - x, paneMin))
            let isSidebar = index == sidebarIndex
            let movesToTrailing = sidebarOnRight && isSidebar
            let insets = pane.splitPaneInsets
            let rect: NSRect
            let view = pane.splitPaneView
            if isLast {
                let occupied = Swift.max(0, fullWidth - width)
                lastTrailingOccupied = occupied
                if !trailingSuspended, let owner = trailingOwner {
                    _ = owner.splitTrailingHost(reservedWidth: trailingHostWidth(reserved: reserved, overlay: overlayActive))
                }
                lastLayoutPane = pane
                lastLayoutLeading = x
                lastLayoutOverlay = overlayActive
                lastPaneMaxX = width
                rect = NSRect(x: 0, y: insets.top, width: width + occupied, height: Swift.max(0, height - insets.top - insets.bottom))
                pane.splitPaneSetSlot(leading: x, trailing: (overlayActive ? 0 : reserved) + occupied, relayout: view.frame.size == rect.size)
            } else {
                var origin = movesToTrailing ? width - paneWidth : x
                if isSidebar, accessoryPane != nil {
                    if movesToTrailing && !accessoryOnRight {
                        accessoryX = origin
                        origin += accessoryWidth
                    } else if !movesToTrailing && accessoryOnRight {
                        origin -= accessoryWidth
                        accessoryX = origin + paneWidth
                    }
                    sidebarEdge = movesToTrailing ? width - paneWidth : x + paneWidth
                }
                let inset = movesToTrailing ? insets.right : insets.left
                rect = NSRect(x: origin + inset, y: insets.top, width: Swift.max(0, paneWidth - insets.left - insets.right), height: Swift.max(0, height - insets.top - insets.bottom))
                pane.splitPaneSetSlot(leading: 0, trailing: 0, relayout: view.frame.size == rect.size)
            }
            setFrame(view, rect)
            if movesToTrailing {
                width -= paneWidth
            } else {
                x += paneWidth
            }
        }

        if let accessoryPane {
            let insets = accessoryPane.splitPaneInsets
            let rect = NSRect(x: accessoryX + insets.left, y: insets.top, width: Swift.max(0, accessoryWidth - insets.left - insets.right), height: Swift.max(0, height - insets.top - insets.bottom))
            let view = accessoryPane.splitPaneView
            setFrame(view, rect)
        }

        layoutBackdrop(overlay: overlayActive, shown: reserved)
        layoutTrailing(reserved: reserved, overlay: overlayActive)

        if let sidebarIndex, let pane = entries[sidebarIndex].pane {
            let frame = pane.splitPaneView.frame
            let edge = sidebarEdge ?? (sidebarSide == .trailing ? frame.minX : frame.maxX)
            let rect = NSRect(x: edge - 5, y: 0, width: 10, height: height)
            if rect != handleFrame {
                handleFrame = rect
                refreshHandleTracking()
            }
        } else if !handleFrame.isEmpty {
            handleFrame = .zero
            refreshHandleTracking()
        }
        orderSubviews()
    }

    public override func accessibilityChildren() -> [Any]? {
        let panes = entries.compactMap { entry -> NSView? in
            guard let pane = entry.pane, pane.splitPaneIsLoaded else { return nil }
            let view = pane.splitPaneView
            return view.superview === self ? view : nil
        }
        let rest = subviews.filter { view in !panes.contains { $0 === view } }
        return NSAccessibility.unignoredChildren(from: panes + rest)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshHandleTracking()
    }

    func refreshHandleTracking() {
        let rect = handleActive && window != nil ? handleFrame : .zero
        if let tracking = handleTracking {
            if tracking.rect == rect { return }
            removeTrackingArea(tracking)
            handleTracking = nil
        }
        guard rect.width > 0, rect.height > 0 else { return }
        let area = NSTrackingArea(rect: rect, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .assumeInside], owner: self, userInfo: nil)
        handleTracking = area
        addTrackingArea(area)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        if handleActive, !isHidden, let superview, inHandle(convert(point, from: superview)) {
            return self
        }
        return super.hitTest(point)
    }

    public override var mouseDownCanMoveWindow: Bool {
        if let window, inHandle(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            return false
        }
        return super.mouseDownCanMoveWindow
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let event, inHandle(convert(event.locationInWindow, from: nil)) {
            return true
        }
        return super.acceptsFirstMouse(for: event)
    }

    private var mouseInHandle: Bool {
        guard let window, let content = window.contentView else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        return inHandle(convert(point, from: nil)) && content.hitTest(point) === self
    }

    private func checkCursor() {
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        if mouseInHandle || (NSEvent.pressedMouseButtons & 1) != 0 {
            let point = sidebarResizePoint(NSPoint(x: handleFrame.midX, y: handleFrame.midY))
            if let cursor = delegate?.splitResizeCursor(at: point) {
                cursor.set()
            } else if state == .minimisize {
                (sidebarSide == .trailing ? NSCursor.resizeLeft : .resizeRight).set()
            } else {
                (sidebarSide == .trailing ? NSCursor.resizeRight : .resizeLeft).set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    private func fromHandleArea(_ event: NSEvent) -> Bool {
        guard let tracking = handleTracking else { return false }
        return event.trackingArea === tracking
    }

    public override func mouseEntered(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseEntered(with: event) }
    }

    public override func mouseExited(with event: NSEvent) {
        if fromHandleArea(event) { checkCursor() } else { super.mouseExited(with: event) }
    }

    public override func cursorUpdate(with event: NSEvent) {
        if fromHandleArea(event) {
            checkCursor()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        if handleTracking != nil, inHandle(convert(event.locationInWindow, from: nil)) {
            checkCursor()
        } else {
            super.mouseMoved(with: event)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard inHandle(convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        endHandleLiveResize()
        handleDown = true
    }

    private func beginHandleLiveResize() {
        guard handleLiveResize == nil, window?.inLiveResize != true else { return }
        var views: [WeakLiveResizeView] = []
        func collect(_ view: NSView) {
            for subview in view.subviews {
                if let loom = subview as? LoomView { views.append(WeakLiveResizeView(view: loom)) }
                collect(subview)
            }
        }
        collect(self)
        handleLiveResize = views
        for entry in views { entry.view?.viewWillStartLiveResize() }
    }

    private func endHandleLiveResize() {
        guard let views = handleLiveResize else { return }
        handleLiveResize = nil
        for entry in views { entry.view?.viewDidEndLiveResize() }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard handleDown else {
            super.mouseDragged(with: event)
            return
        }
        guard delegate?.splitViewIsCanMinimisize() == true else { return }
        checkCursor()
        let current = convert(event.locationInWindow, from: nil)
        if dragStart == .zero {
            dragStart = current
            acceptAllDrags = false
        }
        let threshold = handleFrame.width / 2
        guard acceptAllDrags || abs(dragStart.x - current.x) > threshold || abs(dragStart.y - current.y) > threshold else { return }
        acceptAllDrags = true
        beginHandleLiveResize()
        let point = sidebarResizePoint(current)
        delegate?.splitViewShouldResize(at: point)
        let expandedAccessoryWidth = accessoryWidth(collapsed: false)
        let collapsedAccessoryWidth = accessoryWidth(collapsed: true)
        let usesReleaseThreshold = sidebarSide == .leading && userInterfaceLayoutDirection == .leftToRight
            && (sidebarAccessory == nil || (sidebarAccessory?.side == .leading && expandedAccessoryWidth == collapsedAccessoryWidth))
        let transitionX = usesReleaseThreshold ? point.x : point.x - Swift.max(expandedAccessoryWidth, collapsedAccessoryWidth)
        if transitionX <= 100, state != .minimisize {
            needMinimisize()
        } else if state == .minimisize, transitionX > 100 || (usesReleaseThreshold && transitionX == 100) {
            needFullsize()
        }
    }

    public override func rightMouseUp(with event: NSEvent) {
        super.rightMouseUp(with: event)
        dragStart = .zero
        acceptAllDrags = false
    }

    public override func mouseUp(with event: NSEvent) {
        guard handleDown else {
            super.mouseUp(with: event)
            return
        }
        handleDown = false
        dragStart = .zero
        acceptAllDrags = false
        delegate?.splitViewDidEndResize()
        endHandleLiveResize()
    }

    typealias HandleTracking = NSTrackingArea

    func setSubviewOrder(_ ordered: [NSView]) {
        subviews = ordered
    }
}
#endif
