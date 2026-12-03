import LoomPlatform

final class LoomOpeningPress {
    private static var dispatching: LoomOpeningPress?
    private static var tracking: LoomOpeningPress?

    let event: LoomInputEvent
    private weak var source: LoomView?
    private weak var window: LoomWindow?
    private let start: CGPoint
    private var dragged = false
    private var isProtected = false
    #if os(macOS)
    var monitor: Any?
    #endif
    private(set) var deactivation: NSObjectProtocol?
    var onRelease: ((CGPoint, Bool) -> Void)?

    private init(event: LoomInputEvent, source: LoomView, window: LoomWindow) {
        self.event = event
        self.source = source
        self.window = window
        self.start = window.convertPoint(toScreen: event.locationInWindow)
    }

    static func dispatch(_ event: LoomInputEvent, from source: LoomView, activate: () -> Void) {
        let previous = dispatching
        tracking?.finish(at: nil)
        let press = source.window.map { LoomOpeningPress(event: event, source: source, window: $0) }
        tracking = press
        dispatching = press
        press?.install()
        defer { dispatching = previous }
        activate()
    }

    static func current(in window: LoomWindow?, event: LoomInputEvent? = nil) -> LoomOpeningPress? {
        guard let window, let press = tracking, press.window === window else { return nil }
        if press === dispatching { return press }
        if let event, press.isOpeningDown(event) { return press }
        return nil
    }

    static func event(for source: LoomView) -> LoomInputEvent? {
        guard let press = tracking, press.source === source, press.window === source.window else { return nil }
        return press.event
    }

    static func consume(_ event: LoomInputEvent, from source: LoomView) -> Bool {
        guard let press = tracking, press.source === source else { return false }
        return press.consume(event)
    }

    static func cancel(from source: LoomView) {
        guard let press = tracking, press.source === source else { return }
        press.finish(at: nil)
    }

    func observeDeactivation(_ name: Notification.Name) {
        deactivation = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            self?.finish(at: nil)
        }
    }

    func stopObservingDeactivation() {
        if let deactivation {
            NotificationCenter.default.removeObserver(deactivation)
            self.deactivation = nil
        }
    }

    func protect() {
        guard !isProtected else { return }
        isProtected = true
        source?.openingPressDidPresent()
    }

    private func isOpeningDown(_ event: LoomInputEvent) -> Bool {
        event.type == .leftMouseDown && event.timestamp == self.event.timestamp && event.eventNumber == self.event.eventNumber
    }

    func consume(_ event: LoomInputEvent) -> Bool {
        guard isInstalled, event.timestamp >= self.event.timestamp else { return false }
        switch event.type {
        case .leftMouseDown:
            if isOpeningDown(event) { return isProtected }
            finish(at: nil)
            return false
        case .leftMouseDragged:
            let point = screenPoint(of: event)
            dragged = dragged || hypot(point.x - start.x, point.y - start.y) >= 3
            return isProtected
        case .leftMouseUp:
            let consumed = isProtected
            finish(at: consumed ? screenPoint(of: event) : nil)
            return consumed
        default:
            return false
        }
    }

    private func screenPoint(of event: LoomInputEvent) -> CGPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    private func finish(at point: CGPoint?) {
        if Self.tracking === self { Self.tracking = nil }
        uninstall()
        let release = onRelease
        onRelease = nil
        if isProtected { source?.openingPressDidFinish(at: point) }
        if let point { release?(point, dragged) }
    }
}

public extension LoomView {
    var pressTapEvent: LoomInputEvent? { LoomOpeningPress.event(for: self) }

    static func protectOpeningPress(in window: LoomWindow?) {
        LoomOpeningPress.current(in: window)?.protect()
    }
}
