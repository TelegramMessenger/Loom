#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView: NSTextFieldDelegate {
    public override var isFlipped: Bool { true }

    public override func makeBackingLayer() -> CALayer { LoomRootLayer() }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        let space = LoomRasterSpace.of(window)
        if s != renderer.scale {
            renderer.scale = s
            renderer.space = space
            layoutEngine.scale = s
            textSystem.scale = s
            runtime.root.invalidateSubtreeLayout()
            renderer.detach(runtime.root)
            update(force: true)
        } else if space !== renderer.space {
            renderer.space = space
            renderer.respace(runtime.root)
        }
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
        if changed {
            if renderer.screenWallpapers.count > 0 {
                for e in renderer.screenWallpapers.allObjects {
                    e.dirty.insert(.paint)
                    var p: Element? = e
                    while let x = p { x.touched = true; p = x.parent }
                }
            }
            let meta = runtime.document.meta
            if let slot = meta["widthState"]?.asString {
                runtime.set(slot, .int(Int(newSize.width)))
            }
            if let slot = meta["heightState"]?.asString {
                runtime.set(slot, .int(Int(newSize.height)))
            }
            update(force: !keepsLayoutOnResize || !committed)
            frameClock?.refresh()
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { releasePointerLock() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        noteImageVisibility()
        if window == nil {
            runtime.cancelScheduledActions()
            if runtime.trust < .app { runtime.cancelPendingAwaits() }
            endLiveResizeState(relayout: false)
        } else if !inLiveResize, liveResizing || resizedWidthDuringLiveResize || layoutEngine.visibleResizeOnly {
            endLiveResizeState(relayout: true)
        }
        for plugin in plugins { plugin.windowChanged(self) }
        if window == nil { cancelReorder(revert: true); endGlassPress(animated: false); pressEnd(at: nil); cancelScrollGestures() }
        if window == nil { finishAllReveals() }
        if window == nil { endPaging() }
        if window == nil { cancelToggleDrag(); removeToggleEscape() }
        if window == nil { plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false) }
        observeKeyWindow(window)
        if window == nil { clearTextSelection(); updateLinkCursor(nil) }
        if window != nil {
            joinedWindow = true
            refreshAfterReveal {
                renderer.reviveAnimations()
                frameClock?.reattach()
                refreshFireTimers()
            }
        } else {
            frameClock?.reattach()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        noteImageVisibility()
        plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false)
        releasePointerLock()
        frameClock?.refresh()
        refreshInlinePlayback()
        refreshFireTimers()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        noteImageVisibility()
        refreshAfterReveal {
            frameClock?.refresh()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    public override var acceptsFirstResponder: Bool {
        guard acceptsFocus else { return false }
        guard let event = NSApp?.currentEvent, event.type == .leftMouseDown,
              let window, event.window === window else { return true }
        let point = convert(event.locationInWindow, from: nil)
        if pointerDeclinesFocus(at: point) { return false }
        guard let preservesPointerFocus else { return true }
        return !preservesPointerFocus(point)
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

    public override func mouseDown(with event: NSEvent) {
        pointerDown(LoomPointerEvent(event, in: self))
    }

    public override func mouseDragged(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if LoomOpeningPress.consume(event, from: self) { return }
        pointerDragged(LoomPointerEvent(event, in: self))
    }

    public override func mouseUp(with event: NSEvent) {
        if LoomOpeningPress.consume(event, from: self) { return }
        pointerUp(LoomPointerEvent(event, in: self))
    }

    public override func rightMouseDown(with event: NSEvent) {
        releasePointerLock()
        if !openContextMenu(event, at: convert(event.locationInWindow, from: nil)) {
            super.rightMouseDown(with: event)
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        scrollWheel(with: event, at: convert(event.locationInWindow, from: nil))
    }

    public override func magnify(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureMagnify(at: convert(event.locationInWindow, from: nil), phase: LoomInputPhase(event.phase), magnification: event.magnification) { super.magnify(with: event) }
    }

    public override func rotate(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureRotate(at: convert(event.locationInWindow, from: nil), phase: LoomInputPhase(event.phase), degrees: CGFloat(event.rotation)) { super.rotate(with: event) }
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

    private func resolvedCursor(at p: CGPoint) -> NSCursor? {
        if let pointerCursor { return pointerCursor(p) }
        return (textCursor(at: p) ?? elementCursor(at: p))?.nsCursor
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

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingArea == nil else { return }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    static var primaryButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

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
            updateHover(p)
            updateChartHover(p)
            if !renderer.scrolls.isEmpty { layerScrollMotion.hover(at: p) }
        }
        for plugin in plugins { plugin.mouseMoved(self, at: p) }
    }

    public override func mouseEntered(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        updateHover(p)
        updateChartHover(p)
    }

    public override func mouseExited(with event: NSEvent) {
        updateLinkCursor(nil)
        updateHover(nil)
        updateChartHover(nil)
        layerScroll?.hover(at: nil)
        for plugin in plugins { plugin.mouseMoved(self, at: nil) }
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

    public func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, let (id, _) = fields.first(where: { $0.value === f }), let e = renderer.controls[id] else { return }
        if !e.style.secretField.isEmpty {
            performSecretEdit(e, .string(f.stringValue))
            return
        }
        runtime.writeBinding(e, .string(f.stringValue))
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if !multilineFields.isEmpty, let (id, _) = fields.first(where: { $0.value === control }), multilineFields.contains(id),
           LoomMultilineField.insertsNewline(selector, modifiers: NSApp.currentEvent?.modifierFlags ?? []) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        guard let (id, _) = fields.first(where: { $0.value === control }), let e = renderer.controls[id] else { return false }
        let event = ownKeyEvent(NSApp.currentEvent)
        if routesShortcutKeys, e.style.secretField.isEmpty, let fieldId = fieldId(e),
           let name = LoomView.fieldKeyName(selector, event: event),
           handleTaking("fieldKey", [.string(name), .string(fieldId), .bool(false), LoomView.keyModifiers(event?.modifierFlags ?? [])],
                        directInput: routesShortcutKeys && event.map { !$0.isARepeat } == true) {
            return true
        }
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if !e.style.secretField.isEmpty {
            performSecretSubmit(e, (control as? NSTextField)?.stringValue ?? "")
            return true
        }
        if let a = e.style.onTap {
            runtime.perform(action: a, on: e, arguments: [.string((control as? NSTextField)?.stringValue ?? "")],
                            directInput: routesShortcutKeys && event.map { !$0.isARepeat } == true)
        }
        return true
    }

    func prepareHost() {
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(content)
    }

    func makeField() -> LoomFieldView {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        return field
    }

    func accessibilityContentChanged(structural: Bool) {
        if structural { NSAccessibility.post(element: self, notification: .layoutChanged) }
    }

    func accessibilityFocusChanged() {}

    func show(_ cursor: LoomCursor) {
        cursor.nsCursor?.set()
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

    static let longPressSlop: CGFloat = 2

    func forwardPress(_ event: NSEvent, at p: CGPoint, into view: NSView) {
        guard let target = view.hitTest(p) else { return }
        if target.acceptsFirstResponder { window?.makeFirstResponder(target) }
        target.mouseDown(with: event)
    }

    func passScrollWheel(_ event: NSEvent) {
        super.scrollWheel(with: event)
    }
}

typealias LoomFieldView = NSTextField

extension NSTextField {
    func adopt(_ text: String) {
        if stringValue != text, currentEditor() == nil { stringValue = text }
    }
}

public typealias LoomPlatformCursor = NSCursor
public typealias LoomScrollElasticity = NSScrollView.Elasticity
#endif
