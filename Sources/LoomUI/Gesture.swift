import AppKit
import LoomCore

struct LoomDragGesture {
    weak var element: Element?
    var start: CGPoint
    var grab: CGPoint
    var active = false
    var reported = false
    var anchor: LoomLazyAnchor?
    var samples: [(time: TimeInterval, point: CGPoint)] = []

    static let velocityWindow: TimeInterval = 0.08

    mutating func sample(_ p: CGPoint, at time: TimeInterval) {
        samples.append((time, p))
        if let first = samples.firstIndex(where: { time - $0.time <= LoomDragGesture.velocityWindow }), first > 0 {
            samples.removeFirst(first - 1)
        }
        if samples.count > 32 { samples.removeFirst(samples.count - 32) }
    }

    func velocity(at time: TimeInterval) -> CGPoint {
        guard let last = samples.last, time - last.time <= LoomDragGesture.velocityWindow else { return .zero }
        guard let first = samples.first(where: { last.time - $0.time <= LoomDragGesture.velocityWindow * 1.5 && $0.time < last.time }) else { return .zero }
        let dt = last.time - first.time
        guard dt > 0 else { return .zero }
        return CGPoint(x: (last.point.x - first.point.x) / CGFloat(dt), y: (last.point.y - first.point.y) / CGFloat(dt))
    }
}

extension LoomView {
    public var pointerGestureActive: Bool {
        dragGesture?.active == true || magnifyTarget != nil || rotateTarget != nil
    }

    public func beginDragGesture(at p: CGPoint) {
        gestureMouseDown(p)
    }

    func gestureMouseDown(_ p: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        dragGesture = nil
        guard let (e, grab) = hit(runtime.root, p, { $0.style.onDrag != nil && !$0.style.disabled }) else { return }
        if e.style.yieldsToControls, controlAbove(e, at: p, scrollOnly: false) { return }
        dragGesture = LoomDragGesture(element: e, start: p, grab: grab, anchor: lazyAnchor(for: e))
        dragGesture?.sample(p, at: time)
        if runtime.pinchHandlers { updatePinchRouting() }
    }

    func dragArguments(_ e: Element, _ g: inout LoomDragGesture, dx: CGFloat, dy: CGFloat, ended: Bool, time: TimeInterval) -> [Value] {
        let v = g.velocity(at: time)
        let began = !g.reported
        g.reported = true
        let rtl = e.rightToLeft
        return [.double(Double(rtl ? -dx : dx)), .double(Double(dy)), .bool(ended), .double(Double(logicalX(g.grab.x, in: e))), .double(Double(g.grab.y)),
                .double(Double(rtl ? -v.x : v.x)), .double(Double(v.y)), .bool(began), LoomView.keyModifiers(NSEvent.modifierFlags)]
    }

    func armDragAfterLongPress(_ pressed: Element) {
        guard pressed.style.longPressDelay != nil, var g = dragGesture, let e = g.element, !g.active, pressed === e || isDescendant(pressed, of: e) else { return }
        g.active = true
        dragGesture = g
    }

    func dragThreshold(for e: Element) -> CGFloat {
        runtime.hasDragThresholds ? e.style.dragThreshold ?? dragThreshold : dragThreshold
    }

    var pressSlop: CGFloat {
        guard runtime.hasDragThresholds, let e = dragGesture?.element else { return dragThreshold }
        return dragThreshold(for: e)
    }

    func isDescendant(_ x: Element, of e: Element) -> Bool {
        var current = x.parent
        while let c = current {
            if c === e { return true }
            current = c.parent
        }
        return false
    }

    func isControl(_ x: Element, scrollOnly: Bool) -> Bool {
        if x.kind.isScroll || x.kind == .list || x.kind == .hlist { return true }
        if scrollOnly { return false }
        return isInteractive(x) || x.style.onPress != nil || x.kind == .textField || x.kind.isFieldInput
    }

    func controlAbove(_ e: Element, at p: CGPoint, scrollOnly: Bool) -> Bool {
        guard let top = hit(runtime.root, p, { $0 === e || self.isDescendant($0, of: e) || self.isControl($0, scrollOnly: scrollOnly) })?.0 else { return false }
        return top !== e && !isDescendant(top, of: e)
    }

    func pointerDeclinesFocus(at p: CGPoint) -> Bool {
        guard runtime.declinesFocus else { return false }
        guard let top = hit(runtime.root, p, { $0.style.declinesFocus || self.isControl($0, scrollOnly: false) })?.0 else { return false }
        return top.style.declinesFocus
    }

    func gestureMouseDragged(_ p: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard var g = dragGesture, let e = currentDragElement(&g), let action = e.style.onDrag else { return false }
        g.sample(p, at: time)
        dragGesture = g
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        if !g.active {
            let threshold = dragThreshold(for: e)
            guard dx != 0 || dy != 0, dx * dx + dy * dy >= threshold * threshold else { return false }
            g.active = true
            dragGesture = g
        }
        renderer.tracking = true
        deferOffscreenRows()
        let arguments = dragArguments(e, &g, dx: dx, dy: dy, ended: false, time: time)
        dragGesture = g
        runtime.perform(action: action, on: e, arguments: arguments)
        updateIfPending()
        renderer.tracking = false
        return true
    }

    func doubleTapMouseUp(_ p: CGPoint, clicks: Int) {
        guard clicks == 2, let (e, local) = hit(runtime.root, p, { $0.style.onDoubleTap != nil && !$0.style.disabled }), let action = e.style.onDoubleTap else { return }
        runtime.perform(action: action, on: e, arguments: [.double(Double(local.x)), .double(Double(local.y))])
    }

    func gestureMouseUp(_ p: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        defer { dragGesture = nil }
        guard var g = dragGesture, let e = currentDragElement(&g), let action = e.style.onDrag else { return false }
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        guard g.active || (dragThreshold(for: e) == 0 && (dx != 0 || dy != 0)) else { return false }
        if g.samples.last?.point != p { g.sample(p, at: time) }
        runtime.perform(action: action, on: e, arguments: dragArguments(e, &g, dx: dx, dy: dy, ended: true, time: time))
        return true
    }

    func gestureMagnify(at p: CGPoint, phase: NSEvent.Phase, magnification: CGFloat) -> Bool {
        guard runtime.pinchHandlers else { return false }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !magnifyResolved {
            magnifyResolved = true
            if let active = activePointerTarget({ $0.style.onMagnify != nil }) {
                magnifyTarget = active
            } else {
                magnifyTarget = hit(runtime.root, p, { $0.style.onMagnify != nil && !$0.style.disabled })?.0
                if let t = magnifyTarget, t.style.yieldsToControls, controlAbove(t, at: p, scrollOnly: false) { magnifyTarget = nil }
            }
        }
        let target = magnifyTarget
        if ended {
            magnifyTarget = nil
            magnifyResolved = false
        }
        guard let e = target, let action = e.style.onMagnify else { return false }
        renderer.tracking = true
        let local = localPoint(p, in: e)
        runtime.perform(action: action, on: e, arguments: [.double(Double(magnification)), .bool(ended), .double(Double(local.x)), .double(Double(local.y)), .bool(phase == .cancelled)])
        updateNow()
        renderer.tracking = false
        return true
    }

    func gestureRotate(at p: CGPoint, phase: NSEvent.Phase, degrees: CGFloat) -> Bool {
        guard runtime.pinchHandlers else { return false }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !rotateResolved {
            rotateResolved = true
            if let active = activePointerTarget({ $0.style.onRotate != nil }) {
                rotateTarget = active
            } else {
                rotateTarget = hit(runtime.root, p, { $0.style.onRotate != nil && !$0.style.disabled })?.0
                if let t = rotateTarget, t.style.yieldsToControls, controlAbove(t, at: p, scrollOnly: false) { rotateTarget = nil }
            }
        }
        let target = rotateTarget
        if ended {
            rotateTarget = nil
            rotateResolved = false
        }
        guard let e = target, let action = e.style.onRotate else { return false }
        renderer.tracking = true
        let local = localPoint(p, in: e)
        runtime.perform(action: action, on: e, arguments: [.double(Double(degrees)), .bool(ended), .double(Double(local.x)), .double(Double(local.y)), .bool(phase == .cancelled)])
        updateNow()
        renderer.tracking = false
        return true
    }

    func pressBegin(at p: CGPoint) {
        guard runtime.pressHandlers else { return }
        pressEnd(at: nil)
        guard let (e, local) = hit(runtime.root, p, { $0.style.onPress != nil && !$0.style.disabled }), let action = e.style.onPress else { return }
        if e.style.yieldsToControls, controlAbove(e, at: p, scrollOnly: false) { return }
        pressElement = e
        pressAnchor = lazyAnchor(for: e)
        pressedPoint = p
        if runtime.pinchHandlers { updatePinchRouting() }
        runtime.perform(action: action, on: e, arguments: [.bool(true), .double(Double(local.x)), .double(Double(local.y))])
    }

    func pressEnd(at p: CGPoint?) {
        guard let e = currentPressElement() else { return }
        pressElement = nil
        pressAnchor = nil
        guard let action = e.style.onPress else { return }
        let point = p ?? pressedPoint
        let origin = rect(of: e).origin
        runtime.perform(action: action, on: e, arguments: [.bool(false), .double(Double(point.x - origin.x)), .double(Double(point.y - origin.y))])
    }

    func localPoint(_ p: CGPoint, in e: Element) -> CGPoint {
        let origin = rect(of: e).origin
        return CGPoint(x: logicalX(p.x - origin.x, in: e), y: p.y - origin.y)
    }

    func logicalX(_ x: CGFloat, in e: Element) -> CGFloat {
        e.rightToLeft ? e.frame.width - x : x
    }

    func gestureScroll(at p: CGPoint, phase: NSEvent.Phase, momentum: NSEvent.Phase, dx: CGFloat, dy: CGFloat, timestamp: TimeInterval, precise: Bool = true, modifiers: NSEvent.ModifierFlags = [], inverted: Bool = false) -> Bool {
        guard runtime.scrollHandlers else { return false }
        scrollPoint = p
        if !momentum.isEmpty {
            guard scrollMomentumClaimed else { return false }
            let target = scrollMomentumTarget
            if momentum == .ended || momentum == .cancelled {
                scrollMomentumClaimed = false
                scrollMomentumTarget = nil
            }
            guard let e = target else { return true }
            let momentumPhase = momentum == .began ? "began" : (momentum == .ended ? "ended" : (momentum == .cancelled ? "cancelled" : "changed"))
            return deliverScroll(e, at: p, dx: dx, dy: dy, phase: "", momentum: true, timestamp: timestamp, precise: precise, modifiers: modifiers, inverted: inverted, momentumPhase: momentumPhase)
        }
        if phase.isEmpty {
            guard let e = scrollHandler(at: p) else { return false }
            return deliverScroll(e, at: p, dx: dx, dy: dy, phase: "", momentum: false, timestamp: timestamp, precise: precise, modifiers: modifiers, inverted: inverted)
        }
        if phase == .mayBegin { return false }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !scrollResolved {
            scrollResolved = true
            scrollMomentumTarget = nil
            scrollMomentumClaimed = false
            scrollTarget = scrollHandler(at: p)
        }
        let target = scrollTarget
        if ended {
            scrollTarget = nil
            scrollResolved = false
            scrollMomentumClaimed = phase == .ended && target != nil
            scrollMomentumTarget = scrollMomentumClaimed ? target : nil
        }
        guard let e = target else { return false }
        let name = phase == .began ? "began" : (phase == .ended ? "ended" : (phase == .cancelled ? "cancelled" : "changed"))
        return deliverScroll(e, at: p, dx: dx, dy: dy, phase: name, momentum: false, timestamp: timestamp, precise: precise, modifiers: modifiers, inverted: inverted)
    }

    func scrollHandler(at p: CGPoint) -> Element? {
        guard let e = hit(runtime.root, p, { $0.style.onScroll != nil && !$0.style.disabled })?.0 else { return nil }
        if e.style.yieldsToControls, controlAbove(e, at: p, scrollOnly: true) { return nil }
        return e
    }

    func cancelScrollGestures() {
        let target = scrollTarget
        scrollTarget = nil
        scrollResolved = false
        scrollMomentumTarget = nil
        scrollMomentumClaimed = false
        magnifyTarget = nil
        rotateTarget = nil
        magnifyResolved = false
        rotateResolved = false
        guard let e = target else { return }
        _ = deliverScroll(e, at: scrollPoint, dx: 0, dy: 0, phase: "cancelled", momentum: false, timestamp: ProcessInfo.processInfo.systemUptime, precise: true, modifiers: [])
    }

    private func deliverScroll(_ e: Element, at p: CGPoint, dx: CGFloat, dy: CGFloat, phase: String, momentum: Bool, timestamp: TimeInterval, precise: Bool, modifiers: NSEvent.ModifierFlags, inverted: Bool = false, momentumPhase: String = "") -> Bool {
        guard let action = e.style.onScroll else { return false }
        let local = localPoint(p, in: e)
        renderer.tracking = true
        runtime.perform(action: action, on: e, arguments: [.double(Double(e.rightToLeft ? -dx : dx)), .double(Double(dy)), .string(phase), .bool(momentum), .double(Double(local.x)), .double(Double(local.y)), .double(timestamp), .bool(precise), LoomView.keyModifiers(modifiers), .bool(inverted), .string(momentumPhase)])
        updateNow()
        renderer.tracking = false
        return true
    }
}
