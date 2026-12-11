#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

public typealias LoomPlatformCursor = LoomCursor

public enum LoomScrollElasticity {
    case automatic
    case none
    case allowed
}

extension LoomView {
    static let longPressSlop: CGFloat = 2

    public var isLiveResizing: Bool { liveResizing || inLiveResize }

    func prepareHost() {
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(content)
    }

    func makeField() -> LoomFieldView {
        let field = LoomFieldView(frame: .zero)
        field.owner = self
        return field
    }

    func releasePointerLock() {}

    func hideInputCaptureHint() {}

    func backingPropertiesChanged() {
        let s = window?.backingScaleFactor ?? 1
        guard s != renderer.scale else { return }
        renderer.scale = s
        layoutEngine.scale = s
        textSystem.scale = s
        runtime.root.invalidateSubtreeLayout()
        renderer.detach(runtime.root)
        update(force: true)
    }

    func beginLiveResizeState() {
        liveResizing = true
        resizedWidthDuringLiveResize = false
        layoutEngine.visibleResizeOnly = true
        layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        textSystem.setLiveResizing(true)
    }

    func endLiveResizeState(relayout: Bool) {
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

    func frameSizeWillChange(to newSize: CGSize) {
        if isLiveResizing {
            layoutEngine.visibleResizeOnly = true
            layoutEngine.resizeMargin = max(250, renderer.createMargin + 50)
        }
        guard newSize.width != frame.width else { return }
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

    func frameSizeChanged(to newSize: CGSize) {
        for e in renderer.screenWallpapers.allObjects {
            e.dirty.insert(.paint)
            var p: Element? = e
            while let x = p { x.touched = true; p = x.parent }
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

    func windowChanged() {
        noteImageVisibility()
        if window == nil {
            runtime.cancelScheduledActions()
            if runtime.trust < .app { runtime.cancelPendingAwaits() }
            endLiveResizeState(relayout: false)
        } else {
            backingPropertiesChanged()
            if !inLiveResize, liveResizing || resizedWidthDuringLiveResize || layoutEngine.visibleResizeOnly {
                endLiveResizeState(relayout: true)
            }
        }
        for plugin in plugins { plugin.windowChanged(self) }
        if window == nil {
            cancelReorder(revert: true)
            endGlassPress(animated: false)
            pressEnd(at: nil)
            cancelScrollGestures()
            finishAllReveals()
            endPaging()
            cancelToggleDrag()
            removeToggleEscape()
            plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false)
        }
        observeKeyWindow(window)
        if dropRegistered { registerDropDestination() }
        if window != nil {
            joinedWindow = true
            refreshAfterReveal {
                renderer.reviveAnimations()
                frameClock?.reattach()
                refreshFireTimers()
            }
        } else {
            clearTextSelection()
            linkCursor = false
            frameClock?.reattach()
            refreshInlinePlayback()
            refreshFireTimers()
        }
    }

    func hiddenChanged(_ hidden: Bool) {
        noteImageVisibility()
        guard hidden else {
            refreshAfterReveal {
                frameClock?.refresh()
                refreshInlinePlayback()
                refreshFireTimers()
            }
            return
        }
        plugin(LoomTabGroupPlugin.self)?.cancelSelection(animated: false)
        frameClock?.refresh()
        refreshInlinePlayback()
        refreshFireTimers()
    }

    var takesFirstResponder: Bool {
        guard acceptsFocus else { return false }
        guard let window, let event = window.currentEvent, event.type == .leftMouseDown, event.window === window else { return true }
        let point = convert(event.locationInWindow, from: nil)
        if pointerDeclinesFocus(at: point) { return false }
        guard let preservesPointerFocus else { return true }
        return !preservesPointerFocus(point)
    }

    public func hasControl(at point: CGPoint) -> Bool {
        guard !isHidden, bounds.contains(point) else { return false }
        if hit(runtime.root, point, isInteractive) != nil { return true }
        var native = hitTest(superview.map { convert(point, to: $0) } ?? point)
        while let view = native, view !== self {
            if view is LoomFieldView || view is any LoomKeyFieldView || view is LoomSearchView || view is LoomTokenizedView { return true }
            native = view.superview
        }
        return false
    }

    func windowPointerHit(_ target: Element, in press: WindowPointerPress) -> (cursor: CGPoint, local: CGPoint)? {
        guard let pressWindow = press.window, window === pressWindow, !isHiddenOrHasHiddenAncestor,
              !target.style.disabled, let contentView = pressWindow.contentView else { return nil }
        let cursor = pressWindow.mouseLocationOutsideOfEventStream
        let point = convert(cursor, from: nil)
        guard visibleRect.contains(point), contentView.hitTest(cursor) === self, let local = pressedHit(target, at: point) else { return nil }
        return (cursor, local)
    }

    func installToggleEscape() {
        guard toggleEscape == nil, window != nil else { return }
        toggleEscape = LoomInputEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53, self.cancelToggleDrag() else { return event }
            return nil
        }
    }

    func removeToggleEscape() {
        guard let monitor = toggleEscape else { return }
        LoomInputEvent.removeMonitor(monitor)
        toggleEscape = nil
    }

    func show(_ cursor: LoomCursor) {
        window?.cursor = cursor
    }

    private func updateLinkCursor(_ p: CGPoint?) {
        if let cursor = p.flatMap({ point in pointerCursor.map { $0(point) } ?? (textCursor(at: point) ?? elementCursor(at: point)) }) {
            show(cursor)
            linkCursor = true
        } else if linkCursor {
            show(.arrow)
            linkCursor = false
        }
    }

    func pointerMoved(to p: CGPoint) {
        if let stale = pressed, window?.pressedMouseButtons == 0 {
            pressed = nil
            firedOnPress = false
            setPressed(stale, false)
        }
        withPointerHits(at: p) {
            updateLinkCursor(p)
            updateHover(p)
            updateChartHover(p)
            if !renderer.scrolls.isEmpty { layerScrollMotion.hover(at: p) }
        }
        for plugin in plugins { plugin.mouseMoved(self, at: p) }
    }

    func pointerExited() {
        updateLinkCursor(nil)
        updateHover(nil)
        updateChartHover(nil)
        layerScroll?.hover(at: nil)
        for plugin in plugins { plugin.mouseMoved(self, at: nil) }
    }

    func forwardPress(_ event: LoomInputEvent, at p: CGPoint, into view: LoomPlatformView) {
        guard let target = view.hitTest(p) else { return }
        if target.acceptsFirstResponder { window?.makeFirstResponder(target) }
        target.mouseDown(with: event)
    }
}
#endif
