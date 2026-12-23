import AppKit
import LoomCore

extension LoomView {
    func observeFocusedField(_ window: NSWindow?) {
        focusedFieldObservation = nil
        guard let window, runtime.document.slot(named: LoomView.focusedFieldSlot) != nil else { return }
        focusedFieldObservation = window.observe(\.firstResponder, options: []) { [weak self] _, _ in
            if Thread.isMainThread { self?.publishFocusedField() } else { DispatchQueue.main.async { self?.publishFocusedField() } }
        }
        publishFocusedField()
    }

    var respondingInputElement: Element? {
        guard let first = window?.firstResponder else { return nil }
        if let field = (first as? LoomKeyFieldResponder)?.field, field.view === self, let e = field.owner { return e }
        let firstView = first as? NSView
        for (id, n) in natives {
            guard let input = n as? LoomNativeTextInput, let e = renderer.controls[id], e.kind == .textField || e.kind.isFieldInput else { continue }
            if input.responder === first || firstView?.isDescendant(of: input.view) == true { return e }
        }
        for (id, field) in fields where field === first || field.currentEditor() === first {
            if let e = renderer.controls[id] { return e }
        }
        return nil
    }
}

extension LoomView: DocumentEventHost {
    var documentEventTime: Double { CACurrentMediaTime() }

    func removeWindowInputMonitor() {
        if let monitor = windowInputMonitor { NSEvent.removeMonitor(monitor) }
        windowInputMonitor = nil
    }

    func updateWindowInputMonitor() {
        let needed = window != nil && runtime.trust == .app && runtime.hasHandler(Self.windowInputHandler)
        if needed, windowInputMonitor == nil {
            windowInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let window = self.window, event.window === window, self.runtime.trust == .app else { return event }
                self.reportWindowInput(event, in: window)
                return event
            }
        } else if !needed {
            removeWindowInputMonitor()
        }
    }

    func reportWindowInput(_ event: NSEvent, in window: NSWindow) {
        let input: DocumentWindowInput
        switch event.type {
        case .scrollWheel:
            let phase: DocumentWindowInput.Phase = event.phase.contains(.began) ? .began : event.phase.contains(.ended) ? .ended
                : event.phase.contains(.cancelled) ? .cancelled : event.phase.isEmpty ? .none : .changed
            input = .scroll(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), phase: phase,
                            precise: event.hasPreciseScrollingDeltas, momentum: !event.momentumPhase.isEmpty)
        case .leftMouseDown: input = .primary(control: event.modifierFlags.contains(.control))
        default: input = .context
        }
        reportWindowInput(input, over: windowInputIsOver(event, in: window))
    }

    private func windowInputIsOver(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard bounds.contains(convert(event.locationInWindow, from: nil)), let content = window.contentView,
              let hit = content.hitTest(content.convert(event.locationInWindow, from: nil)) else { return false }
        return hit.isDescendant(of: self)
    }
}

extension LoomView: LoomGestureHost {
    public var pointerGestureActive: Bool { gestures.isActive }
    package var heldModifiers: LoomModifierFlags { LoomView.input.modifiers }
    package var isInWindow: Bool { window != nil }
    package var tracksPointer: Bool {
        get { renderer.tracking }
        set { renderer.tracking = newValue }
    }

    public func beginDragGesture(at p: CGPoint) {
        gestureMouseDown(p)
    }

    package func dragDidEnd() {
        if !isLiveResizing { settleOffscreenRows() }
    }

    package func monitorPinches(_ handle: @escaping (LoomPinchEvent) -> Bool) -> LoomEventMonitor {
        LoomView.input.monitor([.magnify, .rotate]) { [weak self] event in
            guard let self, let window = self.window, event.eventWindow === window else { return false }
            let magnifies = event.eventKind == .magnify
            return handle(LoomPinchEvent(kind: magnifies ? .magnify : .rotate, location: self.convert(event.locationInWindow, from: nil),
                                         phase: event.eventPhase, amount: magnifies ? event.magnification : CGFloat(event.rotation)))
        }
    }

    func gestureMagnify(_ event: LoomInputEvent, at p: CGPoint) -> Bool {
        gestureMagnify(at: p, phase: event.eventPhase, magnification: event.magnification)
    }

    func gestureRotate(_ event: LoomInputEvent, at p: CGPoint) -> Bool {
        gestureRotate(at: p, phase: event.eventPhase, degrees: CGFloat(event.rotation))
    }

    func gestureScroll(_ event: LoomInputEvent, at p: CGPoint) -> Bool {
        gestureScroll(at: p, phase: event.eventPhase, momentum: event.eventMomentum, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                      timestamp: event.timestamp, precise: event.hasPreciseScrollingDeltas, modifiers: event.eventModifiers, inverted: event.isDirectionInvertedFromDevice)
    }
}

extension LoomView: LoomOpeningPressSource {
    var openingPressWindow: LoomHostWindow? { window }
    var openingPressInput: LoomInputHost { LoomView.input }
}

public extension LoomView {
    static func protectOpeningPress(in window: LoomHostWindow?) {
        LoomOpeningPress.current(in: window)?.protect()
    }

    func routeCapturedPointer(_ event: NSEvent) -> Bool { routeCapturedPointer(event as LoomInputEvent) }
    func capturesGesture(_ event: NSEvent) -> Bool { capturesGesture(event as LoomInputEvent) }
    func deliverCapturedGesture(_ event: NSEvent) { deliverCapturedGesture(event as LoomInputEvent) }
}

extension LoomView {
    static func cursor(named name: String) -> NSCursor? {
        switch name {
        case "arrow": return .arrow
        case "pointingHand", "pointer": return .pointingHand
        case "iBeam", "text": return .iBeam
        case "iBeamVertical": return .iBeamCursorForVerticalLayout
        case "crosshair": return .crosshair
        case "openHand": return .openHand
        case "closedHand": return .closedHand
        case "resizeLeftRight": return .resizeLeftRight
        case "resizeUpDown": return .resizeUpDown
        case "resizeLeft": return .resizeLeft
        case "resizeRight": return .resizeRight
        case "resizeUp": return .resizeUp
        case "resizeDown": return .resizeDown
        case "operationNotAllowed": return .operationNotAllowed
        case "dragCopy": return .dragCopy
        case "dragLink": return .dragLink
        case "contextualMenu": return .contextualMenu
        case "disappearingItem": return .disappearingItem
        case "resizeNorthWestSouthEast": return systemCursor("_windowResizeNorthWestSouthEastCursor")
        case "resizeNorthEastSouthWest": return systemCursor("_windowResizeNorthEastSouthWestCursor")
        default: return nil
        }
    }

    private static func systemCursor(_ selector: String) -> NSCursor? {
        let sel = NSSelectorFromString(selector)
        guard NSCursor.responds(to: sel) else { return nil }
        return NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor
    }

    public func textAction(at point: CGPoint) -> (id: String, payload: Value, frame: CGRect, cursor: NSCursor)? {
        guard let hit = textActionHit(at: point), let e = hit.element else { return nil }
        let origin = rect(of: e).origin
        return (hit.action.id, hit.action.payload, hit.rect.offsetBy(dx: origin.x, dy: origin.y), LoomView.cursor(named: hit.action.cursor) ?? .pointingHand)
    }

    func textActionCursor(at p: CGPoint) -> NSCursor? {
        guard let hit = textActionHit(at: p) else { return nil }
        return LoomView.cursor(named: hit.action.cursor) ?? .pointingHand
    }

    func elementCursor(at p: CGPoint) -> NSCursor? {
        guard Self.buttonPointer || pointerCensus.contains(.cursor), let (e, local) = hit(runtime.root, p, {
            !$0.style.cursor.isEmpty || ($0.kind == .stepSlider && isInteractive($0)) ||
                (Self.buttonPointer && !$0.style.disabled && ($0.kind == .button || $0.style.onTap != nil) && $0.style.accessibilityRole != "none")
        }) else { return nil }
        if e.style.cursor.isEmpty && e.kind != .stepSlider { return .pointingHand }
        if e.style.cursor.isEmpty {
            return (e.renderObject as? StepSliderLayer)?.stepRects.contains { $0.contains(local) } == true ? .pointingHand : nil
        }
        return LoomView.cursor(named: e.style.cursor)
    }
}
