import Foundation
import LoomCore

package protocol LoomGestureHost: AnyObject {
    var runtime: LoomRuntime { get }
    func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)?
    func isInteractive(_ e: Element) -> Bool
    func rect(of e: Element) -> CGRect
}

package struct LoomDragGesture {
    package weak var element: Element?
    package var start: CGPoint
    package var grab: CGPoint
    package var active = false

    package init(element: Element?, start: CGPoint, grab: CGPoint) {
        self.element = element
        self.start = start
        self.grab = grab
    }
}

package struct LoomGestureDelivery {
    package let element: Element
    package let action: Int32
    package let arguments: [Value]
    package let tracks: Bool
}

package enum LoomGestureOutcome {
    case ignored
    case consumed
    case deliver(LoomGestureDelivery)
}

package struct LoomGestureState {
    package typealias Phase = ScrollGestureVelocityModel.Phase

    package var drag: LoomDragGesture?
    package weak var magnifyTarget: Element?
    package var magnifyResolved = false
    package weak var rotateTarget: Element?
    package var rotateResolved = false
    package weak var pressElement: Element?
    package var pressedPoint: CGPoint = .zero
    package weak var scrollTarget: Element?
    package weak var scrollMomentumTarget: Element?
    package var scrollMomentumClaimed = false
    package var scrollPoint: CGPoint = .zero
    package var scrollResolved = false

    package init() {}

    package static func isDescendant(_ x: Element, of e: Element) -> Bool {
        var current = x.parent
        while let c = current {
            if c === e { return true }
            current = c.parent
        }
        return false
    }

    package static func isControl(_ x: Element, scrollOnly: Bool, host: any LoomGestureHost) -> Bool {
        if x.kind.isScroll || x.kind == .list || x.kind == .hlist { return true }
        if scrollOnly { return false }
        return host.isInteractive(x) || x.style.onPress != nil || x.kind == .textField || x.kind.isFieldInput
    }

    package static func controlAbove(_ e: Element, at p: CGPoint, scrollOnly: Bool, host: any LoomGestureHost) -> Bool {
        guard let top = host.hit(host.runtime.root, p, { $0 === e || isDescendant($0, of: e) || isControl($0, scrollOnly: scrollOnly, host: host) })?.0 else { return false }
        return top !== e && !isDescendant(top, of: e)
    }

    package static func pointerDeclinesFocus(at p: CGPoint, host: any LoomGestureHost) -> Bool {
        guard host.runtime.declinesFocus else { return false }
        guard let top = host.hit(host.runtime.root, p, { $0.style.declinesFocus || isControl($0, scrollOnly: false, host: host) })?.0 else { return false }
        return top.style.declinesFocus
    }

    package static func localPoint(_ p: CGPoint, in e: Element, host: any LoomGestureHost) -> CGPoint {
        let origin = host.rect(of: e).origin
        return CGPoint(x: p.x - origin.x, y: p.y - origin.y)
    }

    package static func scrollHandler(at p: CGPoint, host: any LoomGestureHost) -> Element? {
        guard let e = host.hit(host.runtime.root, p, { $0.style.onScroll != nil && !$0.style.disabled })?.0 else { return nil }
        if e.style.yieldsToControls, controlAbove(e, at: p, scrollOnly: true, host: host) { return nil }
        return e
    }

    package static func doubleTap(at p: CGPoint, clicks: Int, host: any LoomGestureHost) -> LoomGestureDelivery? {
        guard clicks == 2, let (e, local) = host.hit(host.runtime.root, p, { $0.style.onDoubleTap != nil && !$0.style.disabled }), let action = e.style.onDoubleTap else { return nil }
        return LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(local.x)), .double(Double(local.y))], tracks: false)
    }

    package mutating func mouseDown(at p: CGPoint, host: any LoomGestureHost) {
        drag = nil
        guard let (e, grab) = host.hit(host.runtime.root, p, { $0.style.onDrag != nil && !$0.style.disabled }) else { return }
        if e.style.yieldsToControls, Self.controlAbove(e, at: p, scrollOnly: false, host: host) { return }
        drag = LoomDragGesture(element: e, start: p, grab: grab)
    }

    package mutating func dragMoved(to p: CGPoint, threshold: CGFloat) -> LoomGestureDelivery? {
        guard var g = drag, let e = g.element, let action = e.style.onDrag else { return nil }
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        if !g.active {
            guard dx != 0 || dy != 0, dx * dx + dy * dy >= threshold * threshold else { return nil }
            g.active = true
            drag = g
        }
        return LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(dx)), .double(Double(dy)), .bool(false), .double(Double(g.grab.x)), .double(Double(g.grab.y))], tracks: true)
    }

    package mutating func dragEnded(at p: CGPoint, threshold: CGFloat) -> LoomGestureDelivery? {
        defer { drag = nil }
        guard let g = drag, let e = g.element, let action = e.style.onDrag else { return nil }
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        guard g.active || (threshold == 0 && (dx != 0 || dy != 0)) else { return nil }
        return LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(dx)), .double(Double(dy)), .bool(true), .double(Double(g.grab.x)), .double(Double(g.grab.y))], tracks: false)
    }

    package mutating func magnify(at p: CGPoint, phase: Phase, magnification: CGFloat, host: any LoomGestureHost) -> LoomGestureDelivery? {
        guard host.runtime.pinchHandlers else { return nil }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !magnifyResolved {
            magnifyResolved = true
            magnifyTarget = host.hit(host.runtime.root, p, { $0.style.onMagnify != nil && !$0.style.disabled })?.0
            if let t = magnifyTarget, t.style.yieldsToControls, Self.controlAbove(t, at: p, scrollOnly: false, host: host) { magnifyTarget = nil }
        }
        let target = magnifyTarget
        if ended {
            magnifyTarget = nil
            magnifyResolved = false
        }
        guard let e = target, let action = e.style.onMagnify else { return nil }
        let local = Self.localPoint(p, in: e, host: host)
        return LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(magnification)), .bool(ended), .double(Double(local.x)), .double(Double(local.y)), .bool(phase == .cancelled)], tracks: true)
    }

    package mutating func rotate(at p: CGPoint, phase: Phase, degrees: CGFloat, host: any LoomGestureHost) -> LoomGestureDelivery? {
        guard host.runtime.pinchHandlers else { return nil }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !rotateResolved {
            rotateResolved = true
            rotateTarget = host.hit(host.runtime.root, p, { $0.style.onRotate != nil && !$0.style.disabled })?.0
            if let t = rotateTarget, t.style.yieldsToControls, Self.controlAbove(t, at: p, scrollOnly: false, host: host) { rotateTarget = nil }
        }
        let target = rotateTarget
        if ended {
            rotateTarget = nil
            rotateResolved = false
        }
        guard let e = target, let action = e.style.onRotate else { return nil }
        let local = Self.localPoint(p, in: e, host: host)
        return LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(degrees)), .bool(ended), .double(Double(local.x)), .double(Double(local.y)), .bool(phase == .cancelled)], tracks: true)
    }

    package mutating func pressBegan(at p: CGPoint, host: any LoomGestureHost) -> LoomGestureDelivery? {
        guard let (e, local) = host.hit(host.runtime.root, p, { $0.style.onPress != nil && !$0.style.disabled }), let action = e.style.onPress else { return nil }
        if e.style.yieldsToControls, Self.controlAbove(e, at: p, scrollOnly: false, host: host) { return nil }
        pressElement = e
        pressedPoint = p
        return LoomGestureDelivery(element: e, action: action, arguments: [.bool(true), .double(Double(local.x)), .double(Double(local.y))], tracks: false)
    }

    package mutating func pressEnded(at p: CGPoint?, host: any LoomGestureHost) -> LoomGestureDelivery? {
        guard let e = pressElement else { return nil }
        pressElement = nil
        guard let action = e.style.onPress else { return nil }
        let point = p ?? pressedPoint
        let origin = host.rect(of: e).origin
        return LoomGestureDelivery(element: e, action: action, arguments: [.bool(false), .double(Double(point.x - origin.x)), .double(Double(point.y - origin.y))], tracks: false)
    }

    package mutating func scroll(at p: CGPoint, phase: Phase, momentum: Phase, dx: CGFloat, dy: CGFloat, timestamp: TimeInterval, precise: Bool, modifiers: Value, host: any LoomGestureHost) -> LoomGestureOutcome {
        guard host.runtime.scrollHandlers else { return .ignored }
        scrollPoint = p
        if !momentum.isEmpty {
            guard scrollMomentumClaimed else { return .ignored }
            let target = scrollMomentumTarget
            if momentum == .ended || momentum == .cancelled {
                scrollMomentumClaimed = false
                scrollMomentumTarget = nil
            }
            guard let e = target else { return .consumed }
            return Self.scrollDelivery(e, at: p, dx: dx, dy: dy, phase: "", momentum: true, timestamp: timestamp, precise: precise, modifiers: modifiers, host: host)
        }
        if phase.isEmpty {
            guard let e = Self.scrollHandler(at: p, host: host) else { return .ignored }
            return Self.scrollDelivery(e, at: p, dx: dx, dy: dy, phase: "", momentum: false, timestamp: timestamp, precise: precise, modifiers: modifiers, host: host)
        }
        if phase == .mayBegin { return .ignored }
        let ended = phase == .ended || phase == .cancelled
        if !ended, phase == .began || !scrollResolved {
            scrollResolved = true
            scrollMomentumTarget = nil
            scrollMomentumClaimed = false
            scrollTarget = Self.scrollHandler(at: p, host: host)
        }
        let target = scrollTarget
        if ended {
            scrollTarget = nil
            scrollResolved = false
            scrollMomentumClaimed = phase == .ended && target != nil
            scrollMomentumTarget = scrollMomentumClaimed ? target : nil
        }
        guard let e = target else { return .ignored }
        let name = phase == .began ? "began" : (phase == .ended ? "ended" : (phase == .cancelled ? "cancelled" : "changed"))
        return Self.scrollDelivery(e, at: p, dx: dx, dy: dy, phase: name, momentum: false, timestamp: timestamp, precise: precise, modifiers: modifiers, host: host)
    }

    package mutating func cancelScrollGestures(host: any LoomGestureHost) -> LoomGestureDelivery? {
        let target = scrollTarget
        scrollTarget = nil
        scrollResolved = false
        scrollMomentumTarget = nil
        scrollMomentumClaimed = false
        magnifyTarget = nil
        rotateTarget = nil
        magnifyResolved = false
        rotateResolved = false
        guard let e = target else { return nil }
        let outcome = Self.scrollDelivery(e, at: scrollPoint, dx: 0, dy: 0, phase: "cancelled", momentum: false, timestamp: ProcessInfo.processInfo.systemUptime, precise: true, modifiers: .list([]), host: host)
        if case let .deliver(delivery) = outcome { return delivery }
        return nil
    }

    private static func scrollDelivery(_ e: Element, at p: CGPoint, dx: CGFloat, dy: CGFloat, phase: String, momentum: Bool, timestamp: TimeInterval, precise: Bool, modifiers: Value, host: any LoomGestureHost) -> LoomGestureOutcome {
        guard let action = e.style.onScroll else { return .ignored }
        let local = localPoint(p, in: e, host: host)
        return .deliver(LoomGestureDelivery(element: e, action: action, arguments: [.double(Double(dx)), .double(Double(dy)), .string(phase), .bool(momentum), .double(Double(local.x)), .double(Double(local.y)), .double(timestamp), .bool(precise), modifiers], tracks: true))
    }
}
