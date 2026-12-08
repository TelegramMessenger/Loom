#if os(macOS)
import LoomPlatform
import LoomCore

typealias LoomFieldView = NSTextField

extension LoomView: NSTextFieldDelegate {
    public override var isFlipped: Bool { true }

    public override func makeBackingLayer() -> CALayer { LoomRootLayer() }

    func prepareHost() {
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(content)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        backingPropertiesChanged()
    }

    public internal(set) var focused: Element? {
        get { focusedElement }
        set { focusedElement = newValue }
    }

    func postAccessibilityLayoutChange() {
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    public var isLiveResizing: Bool { liveResizing || inLiveResize }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        liveResizing = true
        resizedWidthDuringLiveResize = false
        layoutEngine.visibleResizeOnly = true
        layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        textSystem.setLiveResizing(true)
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        endLiveResizeState(relayout: true)
    }

    private func endLiveResizeState(relayout: Bool) {
        liveResizing = false
        layoutEngine.visibleResizeOnly = false
        textSystem.setLiveResizing(false)
        let hadDeferred = layoutEngine.takeDeferredResize()
        if resizedWidthDuringLiveResize {
            resizedWidthDuringLiveResize = false
            textSystem.forgetWidths()
            textSystem.dropSizedBoxes()
            forgetWarmRanges()
        }
        guard relayout else { return }
        if hadDeferred, committed {
            update(force: true)
        } else {
            if hasTooltips { syncTooltips() }
            schedulePrefetch()
        }
    }

    public override func setFrameSize(_ newSize: CGSize) {
        let changed = newSize != frame.size
        if isLiveResizing {
            layoutEngine.visibleResizeOnly = true
            layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        }
        if newSize.width != frame.width {
            if isLiveResizing {
                if !resizedWidthDuringLiveResize {
                    resizedWidthDuringLiveResize = true
                    textSystem.setLiveResizing(true)
                }
            } else if !keepsLayoutOnResize {
                textSystem.forgetWidths()
                textSystem.dropSizedBoxes()
                forgetWarmRanges()
            }
        }
        super.setFrameSize(newSize)
        if changed { frameSizeChanged(to: newSize) }
    }

    var scrollBounces: Bool { scrollElasticity != .none }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        windowWillChange(to: newWindow)
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            layoutPrefetchContactIsDown = false
            endLiveResizeState(relayout: false)
            updateLinkCursor(nil)
        } else if !inLiveResize, liveResizing || resizedWidthDuringLiveResize || layoutEngine.visibleResizeOnly {
            endLiveResizeState(relayout: true)
        }
        windowChanged()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        releasePointerLock()
        hiddenChanged(true)
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        hiddenChanged(false)
    }

    public override func hitTest(_ point: CGPoint) -> NSView? {
        let view = super.hitTest(point)
        guard passesThroughUnpainted, view === self else { return view }
        return takesClick(at: convert(point, from: superview)) ? self : nil
    }

    public override var acceptsFirstResponder: Bool {
        guard acceptsFocus else { return false }
        guard let event = NSApp?.currentEvent, event.type == .leftMouseDown,
              let window, event.window === window else { return true }
        return pointerAllowsFocus(at: convert(event.locationInWindow, from: nil))
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public func hasControl(at point: CGPoint) -> Bool {
        guard !isHidden, bounds.contains(point) else { return false }
        if hit(runtime.root, point, isInteractive) != nil { return true }
        var native = hitTest(superview.map { convert(point, to: $0) } ?? point)
        while let view = native, view !== self {
            if view is NSControl || view is NSText { return true }
            native = view.superview
        }
        return false
    }

    public override var mouseDownCanMoveWindow: Bool {
        guard let window else { return super.mouseDownCanMoveWindow }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return hit(runtime.root, point, isInteractive) == nil && super.mouseDownCanMoveWindow
    }

    public override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(copy(_:)) { return selectedText != nil }
        return super.responds(to: aSelector)
    }

    func configureLayoutPrefetchContacts() {}

    public override func mouseDown(with event: NSEvent) {
        if prefetchesBudgetedLazyListsAfterLayout != nil { layoutPrefetchContactIsDown = true }
        pointerDown(with: event)
    }

    func pluginsTakePress(at p: CGPoint, event: NSEvent) -> Bool {
        plugins.contains(where: { $0.mouseDown(self, at: p, event: event) })
    }

    public override func mouseDragged(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        pointerDragged(with: event)
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            if layoutPrefetchContactIsDown {
                layoutPrefetchContactIsDown = false
                layoutPrefetchContactEnded()
            }
        }
        pointerUp(with: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        releasePointerLock()
        if !contextPress(with: event) { super.rightMouseDown(with: event) }
    }

    public override func scrollWheel(with event: NSEvent) {
        pointerScrolled(with: event)
    }

    func passScrollWheel(_ event: NSEvent) {
        super.scrollWheel(with: event)
    }

    public override func magnify(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !magnifyGesture(with: event) { super.magnify(with: event) }
    }

    public override func rotate(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !rotateGesture(with: event) { super.rotate(with: event) }
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { releasePointerLock() }
        keyPressed(event)
    }

    func passKeyDown(_ event: NSEvent) {
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        if !keyReleased(event) { super.keyUp(with: event) }
    }

    func forwardPress(_ event: NSEvent, at p: CGPoint, into view: NSView) {
        guard let target = view.hitTest(p) else { return }
        if target.acceptsFirstResponder { window?.makeFirstResponder(target) }
        target.mouseDown(with: event)
    }

    func windowPointerHit(_ target: Element, in press: WindowPointerPress) -> (cursor: CGPoint, local: CGPoint)? {
        guard let pressWindow = press.window, window === pressWindow, !isHiddenOrHasHiddenAncestor,
              !target.style.disabled, let contentView = pressWindow.contentView else { return nil }
        let cursor = pressWindow.mouseLocationOutsideOfEventStream
        let point = convert(cursor, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let contentPoint = contentView.superview?.convert(cursor, from: nil) ?? cursor
        guard contentView.hitTest(contentPoint) === self, let local = pressedHit(target, at: point) else { return nil }
        return (cursor, local)
    }

    func installToggleEscape() {
        guard toggleEscape == nil, window != nil else { return }
        toggleEscape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53, self.cancelToggleDrag() else { return event }
            return nil
        }
    }

    func removeToggleEscape() {
        if let m = toggleEscape {
            NSEvent.removeMonitor(m)
            toggleEscape = nil
        }
    }

    func sortSubviews(by ranks: [ObjectIdentifier: Int]) {
        var ranks = ranks
        withUnsafeMutablePointer(to: &ranks) { pointer in
            sortSubviews({ a, b, context in
                guard let ranks = context?.assumingMemoryBound(to: [ObjectIdentifier: Int].self).pointee else { return .orderedSame }
                let x = ranks[ObjectIdentifier(a)] ?? 0, y = ranks[ObjectIdentifier(b)] ?? 0
                return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
            }, context: pointer)
        }
    }

    private func resolvedCursor(at p: CGPoint) -> NSCursor? {
        if let pointerCursor { return pointerCursor(p) }
        return textCursor(at: p) ?? elementCursor(at: p)
    }

    private func updateLinkCursor(_ p: CGPoint?) {
        if let cursor = p.flatMap({ resolvedCursor(at: $0) }) {
            cursor.set()
            linkCursor = true
        } else if linkCursor {
            NSCursor.arrow.set()
            linkCursor = false
        }
    }

    private func updateChartCursor(_ p: CGPoint) {
        if renderer.chartPreviews.count > 0, let (e, local) = hit(runtime.root, p, { $0.kind == .chartPreview }), let l = e.renderObject as? ChartPreviewLayer, let cursor = l.cursor(at: local) {
            cursor.set()
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingArea == nil else { return }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    static var primaryButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    static let longPressSlop: CGFloat = 2

    public override func mouseMoved(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if let stale = pressed, !LoomView.primaryButtonDown() {
            pressed = nil
            firedOnPress = false
            setPressed(stale, false)
        }
        let p = convert(event.locationInWindow, from: nil)
        withPointerHits(at: p) {
            updateLinkCursor(p)
            hover(at: p)
            updateChartCursor(p)
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        updateHover(p)
        updateChartHover(p)
        updateChartCursor(p)
    }

    public override func mouseExited(with event: NSEvent) {
        updateLinkCursor(nil)
        endHover()
    }

    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {
        let center = NotificationCenter.default
        let name = NSWindow.willCloseNotification
        center.removeObserver(self, name: name, object: nil)
        center.addObserver(self, selector: #selector(timerWindowWillClose(_:)), name: name, object: nil)
    }

    @objc private func timerWindowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            runtime.cancelScheduledActions()
        }
    }

    func makeField() -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        return field
    }

    func reshapeField(_ field: NSTextField, multiline: Bool, id: ObjectIdentifier) -> NSTextField {
        LoomMultilineField.configure(field, multiline: multiline)
        return field
    }

    func applyFieldAttributes(_ field: NSTextField, of e: Element, identifier: String) {
        let enabled = !e.style.disabled
        if field.isEnabled != enabled {
            if !enabled, field.currentEditor() != nil { _ = field.abortEditing() }
            field.isEnabled = enabled
        }
        field.identifier = NSUserInterfaceItemIdentifier(identifier)
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField else { return }
        fieldTextChanged(f)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if !multilineFields.isEmpty, let (id, _) = fields.first(where: { $0.value === control }), multilineFields.contains(id),
           LoomMultilineField.insertsNewline(selector, modifiers: NSApp.currentEvent?.modifierFlags ?? []) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        guard let field = control as? NSTextField, let (id, _) = fields.first(where: { $0.value === control }), let e = renderer.controls[id] else { return false }
        let event = ownKeyEvent(NSApp.currentEvent)
        let directInput = routesShortcutKeys && event.map { !$0.isARepeat } == true
        if routesShortcutKeys, e.style.secretField.isEmpty, let fieldId = fieldId(e),
           let name = LoomView.fieldKeyName(selector, event: event),
           handleTaking("fieldKey", [.string(name), .string(fieldId), .bool(false), LoomView.keyModifiers(event?.modifierFlags ?? [])], directInput: directInput) {
            return true
        }
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        return submitField(field, directInput: directInput)
    }
}
#endif
