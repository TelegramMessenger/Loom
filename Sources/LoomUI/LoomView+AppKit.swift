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

    public override func setFrameSize(_ newSize: NSSize) {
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
        windowPointerPress = nil
        if onKeyboardFocus != nil, window?.firstResponder !== self { window?.makeFirstResponder(self) }
        let p = convert(event.locationInWindow, from: nil)
        if let stale = pressed {
            pressed = nil
            setPressed(stale, false)
        }
        dropToggle()
        firedOnPress = false
        if pointerLockState == nil, runtime.lookHandlers {
            pointerLockMouseDown(event, at: p)
            if pointerLockState != nil { return }
        }
        if event.modifierFlags.contains(.control),
           hit(runtime.root, p, isInteractive).map({ $0.0.kind == .segments && $0.0.style.overlapping }) != true {
            if !usesNativeParagraphTextInteraction, !preservesResponderForSelectionOnlyMenu(at: p) { takeFocus(at: p) }
            if event.clickCount == 1 { openContextMenu(event, at: p) }
            return
        }
        pressBegin(at: p)
        if event.clickCount != 1, usesTableRowPointerActivation { return }
        if preservesResponderForSelectionOnlyMenu(at: p, passiveOnly: true) {
            if let concealed = spoiler(at: p) {
                clearTextSelection()
                pressedSpoiler = concealed
            } else {
                pressedLink = link(at: p)
            }
            return
        }
        if revealMouseDown(p) { return }
        if layerScrollMotion.scrollerMouseDown(at: p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDown(self, at: p, event: event) }) { return }
        if lazyFieldMouseDown(event, p) { return }
        if let s = spoiler(at: p) {
            clearTextSelection()
            takeFocus(at: p)
            pressedSpoiler = s
            return
        }
        let keepsSelection = preservesTextSelectionOnPress != nil && textSelection.hasSelection
            && hit(runtime.root, p, isInteractive).map { preservesSelection(on: $0.0) } == true
        let onText = !keepsSelection && selectionMouseDown(event, p)
        if usesNativeParagraphTextInteraction, !onText, !event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(nil)
        }
        if let l = link(at: p) {
            if !usesNativeParagraphTextInteraction { takeFocus(at: p) }
            pressedLink = l
            return
        }
        if onText || usesNativeParagraphTextInteraction { return }
        gestureMouseDown(p)
        reorderMouseDown(p)
        guard let (e, local) = hit(runtime.root, p, isInteractive) else {
            if let (target, _) = hit(runtime.root, p, { _ in true }), focusTextInput(near: target) { return }
            takeFocus(at: p)
            return
        }
        takeFocus(at: p)
        if e.kind == .slider {
            if e.style.knob != nil, e.style.lineWidth == nil, !e.style.vertical {
                if event.clickCount == 2 {
                    setSlider(e, e.style.origin ?? e.style.minValue)
                    return
                }
                dragging = e
                scrub(e, "start", nil)
                slide(e, local)
                return
            }
            dragging = e
            if e.style.vertical {
                knobGrab = verticalKnobHit(e, local) ? p : nil
                return
            }
            if e.style.lineWidth != nil { scrub(e, "start", nil) }
            if e.style.lineWidth == nil {
                slide(e, local)
            } else if let l = e.renderObject as? BarLayer, let bar = l.linear, !bar.live {
                bar.scrub(bar.fraction(atX: local.x, bounds: l.bounds, scale: l.contentsScale), bounds: l.bounds, scale: l.contentsScale)
                scrub(e, "move", nil)
            }
            return
        }
        if e.kind == .segments, let l = e.renderObject as? SegmentsLayer {
            segmentsTracking = e
            l.press(at: l.convert(p, from: content))
            return
        }
        if e.kind == .chartPreview, let l = e.renderObject as? ChartPreviewLayer {
            chartPreviewTracking = e
            let localPt = l.convert(p, from: content)
            if let nextRange = l.beginDrag(at: localPt, clickCount: event.clickCount) {
                applyChartRange(e, nextRange)
            }
            return
        }
        if e.kind == .chart, let l = e.renderObject as? ChartLayer {
            chartScrubTracking = (e, false)
            l.hover(at: l.convert(p, from: content))
            return
        }
        if e.kind == .chartLegend, let l = e.renderObject as? ChartLegendLayer {
            let localPt = l.convert(p, from: content)
            if let idx = l.hitChip(at: localPt) {
                chartLegendLongPress?.cancel()
                chartLegendPressed = (e, idx, false)
                let work = DispatchWorkItem { [weak self, weak e] in
                    guard let self, let e, let pressed = self.chartLegendPressed, pressed.element === e, pressed.index == idx, !pressed.soloed else { return }
                    self.chartLegendPressed?.soloed = true
                    if let layer = e.renderObject as? ChartLegendLayer, let ids = layer.solo(index: idx) {
                        self.applyChartVisible(e, ids)
                    }
                }
                chartLegendLongPress = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
            return
        }
        pressed = e
        if usesWindowPointerForPressTarget?(e) == true {
            windowPointerPress = WindowPointerPress(window: window)
        }
        setPressed(e, true)
        beginGlassPress(e, p)
        liftToggle(at: p)
        scheduleLongPress(e, at: p, windowPoint: event.locationInWindow)
        if e.style.tapOnPress {
            firedOnPress = true
            LoomOpeningPress.dispatch(event, from: self) {
                activate(e, at: hit(runtime.root, p, { $0 === e })?.1)
            }
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if LoomOpeningPress.consume(event, from: self) { return }
        if pressElement != nil { pressedPoint = convert(event.locationInWindow, from: nil) }
        if selectionMouseDragged(event) {
            if textSelection.hasSelection { pressedLink = nil }
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        if layerScroll?.scrollerMouseDragged(at: p) == true { return }
        if revealMouseDragged(p) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseDragged(self, at: p) }) { return }
        if let e = dragging, e.style.vertical {
            if let last = knobGrab {
                knobGrab = p
                nudgeVertical(e, by: last.y - p.y)
            }
            return
        }
        if let e = dragging, let l = e.renderObject as? CALayer {
            let local = l.convert(CGPoint(x: p.x, y: p.y), from: content)
            slide(e, local)
            return
        }
        if let e = segmentsTracking {
            if let l = e.renderObject as? SegmentsLayer { l.drag(to: l.convert(p, from: content)) }
            return
        }
        if let e = chartPreviewTracking {
            if let l = e.renderObject as? ChartPreviewLayer, let nextRange = l.continueDrag(to: l.convert(p, from: content)) {
                applyChartRange(e, nextRange, dragging: true)
            }
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking?.dragged = true
            if let l = tracking.element.renderObject as? ChartLayer { l.hover(at: l.convert(p, from: content)) }
            return
        }
        if let legend = chartLegendPressed {
            if let l = legend.element.renderObject as? ChartLegendLayer, l.hitChip(at: l.convert(p, from: content)) != legend.index {
                chartLegendLongPress?.cancel()
                chartLegendLongPress = nil
            }
            return
        }
        if dragToggle(to: p) { return }
        if gestureMouseDragged(p) {
            dropToggle()
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        if reorderMouseDragged(p) {
            if let e = pressed { pressed = nil; firedOnPress = false; setPressed(e, false) }
            return
        }
        glassPress?.update(p, tracking: true, animated: false)
        if let e = pressed {
            pointer = p
            let inside = pressedHit(e, at: p) != nil
            updateHover(p)
            setPressed(e, inside)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if LoomOpeningPress.consume(event, from: self) { return }
        pressEnd(at: convert(event.locationInWindow, from: nil))
        if layerScroll?.scrollerMouseUp(at: convert(event.locationInWindow, from: nil)) == true { return }
        let windowPress = windowPointerPress
        windowPointerPress = nil
        endGlassPress(animated: true)
        if let e = segmentsTracking {
            segmentsTracking = nil
            if let l = e.renderObject as? SegmentsLayer, let pick = l.release(at: l.convert(convert(event.locationInWindow, from: nil), from: content)) {
                pickSegment(e, pick.index, changed: pick.changed)
            }
            return
        }
        if let e = chartPreviewTracking {
            chartPreviewTracking = nil
            (e.renderObject as? ChartPreviewLayer)?.endDrag()
            return
        }
        if let tracking = chartScrubTracking {
            chartScrubTracking = nil
            let e = tracking.element
            if !tracking.dragged, let l = e.renderObject as? ChartLayer {
                let pt = l.convert(convert(event.locationInWindow, from: nil), from: content)
                switch l.click(at: pt) {
                case let .zoom(x, index):
                    runtime.performChartZoom(e, x: x, index: index)
                case .zoomOut:
                    runtime.performChartZoomOut(e)
                case .internalHandled, .none:
                    break
                }
            }
            return
        }
        if let legend = chartLegendPressed {
            chartLegendLongPress?.cancel()
            chartLegendLongPress = nil
            chartLegendPressed = nil
            if !legend.soloed, let l = legend.element.renderObject as? ChartLegendLayer {
                let pt = l.convert(convert(event.locationInWindow, from: nil), from: content)
                if l.hitChip(at: pt) == legend.index, let ids = l.toggle(index: legend.index) {
                    applyChartVisible(legend.element, ids)
                }
            }
            return
        }
        if let e = dragging, e.style.vertical {
            let grabbed = knobGrab != nil
            knobGrab = nil
            if !grabbed, let l = e.renderObject as? CALayer {
                let local = l.convert(convert(event.locationInWindow, from: nil), from: content)
                if l.bounds.contains(local) { clickVertical(e, local) }
            }
        } else if let e = dragging, e.style.lineWidth != nil, let l = e.renderObject as? CALayer {
            let local = l.convert(convert(event.locationInWindow, from: nil), from: content)
            scrub(e, "end", nil)
            if let b = l as? BarLayer, let bar = b.linear {
                let f = bar.fraction(atX: local.x, bounds: b.bounds, scale: b.contentsScale)
                if bar.scrubbing != nil { bar.scrub(nil, bounds: b.bounds, scale: b.contentsScale) }
                setSlider(e, e.style.minValue + Double(Float(f)) * (e.style.maxValue - e.style.minValue))
                scrub(e, "move", nil)
            } else {
                slide(e, local)
            }
        } else if let e = dragging, e.style.knob != nil, let l = e.renderObject as? CALayer {
            slide(e, l.convert(convert(event.locationInWindow, from: nil), from: content))
            scrub(e, "end", nil)
        }
        dragging = nil
        let toggleDragged = toggleDrag?.dragged == true ? liftedToggle : nil
        dropToggle()
        if let s = pressedSpoiler {
            pressedSpoiler = nil
            if spoiler(at: convert(event.locationInWindow, from: nil)) === s { s.reveal() }
            return
        }
        let selecting = pressed.map { preservesSelection(on: $0) } != true && selectionMouseUp(event)
        if let (e, target) = pressedLink {
            pressedLink = nil
            let p = convert(event.locationInWindow, from: nil)
            if event.clickCount == 1, !textSelection.hasSelection, let (now, again) = link(at: p), now === e,
               usesNativeParagraphTextInteraction || again == target { openLink(e, again) }
            return
        }
        if usesNativeParagraphTextInteraction, event.clickCount == 1, !event.modifierFlags.contains(.control),
           !textSelection.hasSelection, let (element, target) = link(at: convert(event.locationInWindow, from: nil)) {
            openLink(element, target)
            return
        }
        if selecting { return }
        if revealMouseUp(convert(event.locationInWindow, from: nil)) { return }
        if !plugins.isEmpty, plugins.contains(where: { $0.mouseUp(self, at: convert(event.locationInWindow, from: nil)) }) { return }
        if reorderMouseUp() { return }
        let release = convert(event.locationInWindow, from: nil)
        let dragged = gestureMouseUp(release)
        if !dragged {
            doubleTapMouseUp(release, clicks: event.clickCount)
        }
        longPress?.cancel()
        longPress = nil
        guard let e = pressed else { return }
        pressed = nil
        let releasesAfterActivation = scalesHostLayerOnPress && e.style.pressScale != 1
        if !releasesAfterActivation { setPressed(e, false) }
        defer { if releasesAfterActivation { setPressed(e, false) } }
        if dragged {
            firedOnPress = false
            firedLongPress = false
            return
        }
        if firedLongPress {
            firedLongPress = false
            return
        }
        let activatesOnRelease = usesTableRowPointerActivation ? !e.style.tapOnPress : !firedOnPress
        firedOnPress = false
        guard activatesOnRelease else { return }
        if let l = toggleDragged, e.renderObject === l {
            if l.isOn != (e.style.value != 0) {
                activate(e, directInput: true)
                updateNow()
            }
            if l.isOn != (e.style.value != 0) { l.move(to: e.style.value != 0, animated: true) }
            return
        }
        let point: CGPoint?
        if let windowPress {
            guard !event.modifierFlags.contains(.control),
                  windowPress.window?.frame.origin == windowPress.windowOrigin else { return }
            point = windowPointerHit(e, in: windowPress)?.local
        } else {
            let release = convert(event.locationInWindow, from: nil)
            point = pressedHit(e, at: release)
        }
        guard let local = point else { return }
        if e.kind == .pieChart {
            if let id = (e.renderObject as? PieChartLayer)?.click(at: local), let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [.string(id)]) }
            return
        }
        activate(e, directInput: true, at: local)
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
        if !gestureMagnify(at: convert(event.locationInWindow, from: nil), phase: event.phase, magnification: event.magnification) { super.magnify(with: event) }
    }

    public override func rotate(with event: NSEvent) {
        if pointerLockState != nil, routeCapturedPointer(event) { return }
        if !gestureRotate(at: convert(event.locationInWindow, from: nil), phase: event.phase, degrees: CGFloat(event.rotation)) { super.rotate(with: event) }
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
#endif
