import LoomPlatform
import LoomCore
import LoomUICore

extension LoomView: LoomGestureHost {}

extension LoomView {
    public var pointerGestureActive: Bool {
        dragGesture?.active == true || magnifyTarget != nil || rotateTarget != nil
    }

    public func beginDragGesture(at p: CGPoint) {
        gestureMouseDown(p)
    }

    private static func phase(_ p: NSEvent.Phase) -> LoomGestureState.Phase { LoomGestureState.Phase(rawValue: p.rawValue) }

    func deliverGesture(_ d: LoomGestureDelivery) {
        guard d.tracks else {
            runtime.perform(action: d.action, on: d.element, arguments: d.arguments)
            return
        }
        renderer.tracking = true
        runtime.perform(action: d.action, on: d.element, arguments: d.arguments)
        updateNow()
        renderer.tracking = false
    }

    func gestureMouseDown(_ p: CGPoint) {
        gestures.mouseDown(at: p, host: self)
    }

    func isDescendant(_ x: Element, of e: Element) -> Bool { LoomGestureState.isDescendant(x, of: e) }

    func isControl(_ x: Element, scrollOnly: Bool) -> Bool { LoomGestureState.isControl(x, scrollOnly: scrollOnly, host: self) }

    func controlAbove(_ e: Element, at p: CGPoint, scrollOnly: Bool) -> Bool { LoomGestureState.controlAbove(e, at: p, scrollOnly: scrollOnly, host: self) }

    func pointerDeclinesFocus(at p: CGPoint) -> Bool { LoomGestureState.pointerDeclinesFocus(at: p, host: self) }

    func gestureMouseDragged(_ p: CGPoint) -> Bool {
        guard let d = gestures.dragMoved(to: p, threshold: dragThreshold) else { return false }
        deliverGesture(d)
        return true
    }

    func doubleTapMouseUp(_ p: CGPoint, clicks: Int) {
        guard let d = LoomGestureState.doubleTap(at: p, clicks: clicks, host: self) else { return }
        deliverGesture(d)
    }

    func gestureMouseUp(_ p: CGPoint) -> Bool {
        guard let d = gestures.dragEnded(at: p, threshold: dragThreshold) else { return false }
        deliverGesture(d)
        return true
    }

    func gestureMagnify(at p: CGPoint, phase: LoomInputEvent.Phase, magnification: CGFloat) -> Bool {
        guard let d = gestures.magnify(at: p, phase: Self.phase(phase), magnification: magnification, host: self) else { return false }
        deliverGesture(d)
        return true
    }

    func gestureRotate(at p: CGPoint, phase: LoomInputEvent.Phase, degrees: CGFloat) -> Bool {
        guard let d = gestures.rotate(at: p, phase: Self.phase(phase), degrees: degrees, host: self) else { return false }
        deliverGesture(d)
        return true
    }

    func pressBegin(at p: CGPoint) {
        guard runtime.pressHandlers else { return }
        pressEnd(at: nil)
        guard let d = gestures.pressBegan(at: p, host: self) else { return }
        deliverGesture(d)
    }

    func pressEnd(at p: CGPoint?) {
        guard let d = gestures.pressEnded(at: p, host: self) else { return }
        deliverGesture(d)
    }

    func localPoint(_ p: CGPoint, in e: Element) -> CGPoint { LoomGestureState.localPoint(p, in: e, host: self) }

    func gestureScroll(at p: CGPoint, phase: LoomInputEvent.Phase, momentum: LoomInputEvent.Phase, dx: CGFloat, dy: CGFloat, timestamp: TimeInterval, precise: Bool = true, modifiers: LoomInputEvent.ModifierFlags = []) -> Bool {
        switch gestures.scroll(at: p, phase: Self.phase(phase), momentum: Self.phase(momentum), dx: dx, dy: dy, timestamp: timestamp, precise: precise, modifiers: LoomView.keyModifiers(modifiers), host: self) {
        case .ignored: return false
        case .consumed: return true
        case let .deliver(d):
            deliverGesture(d)
            return true
        }
    }

    func scrollHandler(at p: CGPoint) -> Element? { LoomGestureState.scrollHandler(at: p, host: self) }

    func cancelScrollGestures() {
        guard let d = gestures.cancelScrollGestures(host: self) else { return }
        deliverGesture(d)
    }
}
