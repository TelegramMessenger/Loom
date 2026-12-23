import AppKit
import LoomCore
import LoomGeometry

public final class LoomMenuWindow: NSPanel {
    private weak var previousMain: NSWindow?
    private var tookMain = false
    private weak var dismissalOwner: NSWindow?
    private weak var topPanel: NSView?

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { true }

    package func show(asMain: Bool, currentMain: NSWindow? = NSApp.mainWindow) {
        if asMain { previousMain = currentMain }
        orderFront(nil)
        if asMain {
            tookMain = true
            makeMain()
        }
    }

    package func dismiss(over owner: LoomHostWindow?, animated: Bool) {
        ignoresMouseEvents = true
        dismissalOwner = owner as? NSWindow
        guard animated else {
            finishDismissal()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = LoomMenuPanel.dismissDuration
            if let timing = LoomMenuPanel.dismissTiming { context.timingFunction = timing }
            animator().alphaValue = 0
        }, completionHandler: {
            self.finishDismissal()
        })
    }

    package func finishDismissal(active: Bool = NSApp.isActive, currentMain: NSWindow? = NSApp.mainWindow, key: NSWindow? = NSApp.keyWindow) {
        let candidate: (NSWindow?) -> LoomMenuWindowDismissalPolicy.Candidate? = { window in
            window.map { .init(isSelf: $0 === self, isVisible: $0.isVisible, canBecomeMain: $0.canBecomeMain) }
        }
        switch LoomMenuWindowDismissalPolicy.restoration(
            tookMain: tookMain,
            appActive: active,
            currentMainIsSelf: currentMain === self,
            currentMainVisible: currentMain?.isVisible == true,
            previousMain: candidate(previousMain),
            keyWindow: candidate(key)
        ) {
        case .previousMain: previousMain?.makeMain()
        case .keyWindow: key?.makeMain()
        case .none: break
        }
        tookMain = false
        previousMain = nil
        dismissalOwner = nil
        orderOut(nil)
        contentView = nil
    }

    package static func finishDismissals(over owner: LoomHostWindow) {
        for case let window as LoomMenuWindow in NSApp.windows where window.dismissalOwner === owner {
            window.finishDismissal()
        }
    }

    package convenience init(over parent: LoomHostWindow?, dark: Bool) {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        animationBehavior = .none
        colorSpace = (parent as? NSWindow)?.colorSpace ?? .sRGB
        appearance = NSAppearance.loom(dark: dark)
        let content = NSView(frame: .zero)
        content.autoresizesSubviews = false
        content.wantsLayer = true
        content.layer?.isOpaque = false
        contentView = content
    }

    package func add(_ surface: LoomMenuSurface) {
        contentView?.addSubview(surface.slot.view)
    }

    package func fit() {
        guard let content = contentView else { return }
        let views = content.subviews.map { (view: $0, frame: convertToScreen($0.frame)) }
        guard let fitted = LoomMenuPlacement.hostFrame(containing: views.map { $0.frame }), frame != fitted else { return }
        setFrame(fitted, display: false)
        for (view, rect) in views {
            view.frame = convertFromScreen(rect)
        }
    }

    package func addTopPanel(_ panel: LoomHost, frame: CGRect, inset: CGFloat, below surface: LoomMenuSurface) {
        guard let view = panel as? NSView else { return }
        let container = NSView(frame: convertFromScreen(frame))
        container.wantsLayer = true
        container.layer?.isOpaque = false
        let size = view.frame.size
        view.removeFromSuperview()
        view.frame = LoomMenuPlacement.topPanelContentFrame(in: frame, content: size, extra: inset)
        container.addSubview(view)
        contentView?.addSubview(container, positioned: .below, relativeTo: surface.slot.view)
        topPanel = container
    }

    package func moveTopPanel(to frame: CGRect) {
        topPanel?.frame = convertFromScreen(frame)
    }

    package func showTopPanel(menu: CGRect, frame: CGRect, cursor: CGPoint) {
        if let topPanel { LoomMenuSurface.appear(topPanel, menu: menu, frame: frame, cursor: cursor) }
    }

    package func isTopPanel(_ event: LoomInputEvent, view: LoomHost?) -> Bool {
        guard let view = view as? NSView, event.eventWindow === self else { return false }
        return contentView?.hitTest(event.locationInWindow)?.isDescendant(of: view) ?? false
    }

    package func route(_ event: LoomInputEvent) -> LoomInputEvent? {
        guard let event = event as? NSEvent, event.window === self, let content = contentView else { return event }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .scrollWheel, .mouseMoved:
            if let hit = content.hitTest(event.locationInWindow), hit !== content, hit !== topPanel { return event }
        default:
            return event
        }
        let point = convertPoint(toScreen: event.locationInWindow)
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: windowNumber)
        guard let window = NSApp.window(withWindowNumber: number) else { return nil }
        let wheel = event.type == .scrollWheel
        let moved = wheel || event.type == .mouseMoved
        let mouse = NSEvent.mouseEvent(with: wheel ? .mouseMoved : event.type, location: window.convertPoint(fromScreen: point),
            modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: number, context: nil,
            eventNumber: moved ? 0 : event.eventNumber, clickCount: moved ? 0 : event.clickCount, pressure: moved ? 0 : event.pressure)
        guard wheel else { return mouse }
        guard let source = event.cgEvent, let target = mouse?.cgEvent else { return nil }
        target.type = .scrollWheel
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventDeltaAxis3,
                                    .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventPointDeltaAxis3,
                                    .scrollWheelEventIsContinuous, .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventScrollCount] {
            target.setIntegerValueField(field, value: source.getIntegerValueField(field))
        }
        for field: CGEventField in [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis3] {
            target.setDoubleValueField(field, value: source.getDoubleValueField(field))
        }
        return NSEvent(cgEvent: target)
    }
}

package struct LoomMenuScreen {
    package let visibleFrame: CGRect
    package let scale: CGFloat

    init(_ screen: NSScreen) {
        visibleFrame = screen.visibleFrame
        scale = screen.backingScaleFactor
    }

    package static var main: LoomMenuScreen? { NSScreen.main.map(LoomMenuScreen.init) }
    package static var pointer: CGPoint { NSEvent.mouseLocation }
}

extension LoomHostWindow {
    package var menuScreen: LoomMenuScreen? { (self as? NSWindow)?.screen.map(LoomMenuScreen.init) }
    package var fillsScreen: Bool { (self as? NSWindow)?.styleMask.contains(.fullScreen) == true }
}

extension LoomHost {
    package var owningWindow: LoomHostWindow? { (self as? NSView)?.window }

    package var screenFrame: CGRect? {
        guard let view = self as? NSView, let window = view.window, let superview = view.superview else { return nil }
        return window.convertToScreen(superview.convert(view.frame, to: nil))
    }

    package func screenRect(_ rect: CGRect) -> CGRect {
        guard let view = self as? NSView, let window = view.window else { return rect }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    package func point(fromScreen point: CGPoint) -> CGPoint {
        guard let view = self as? NSView, let window = view.window else { return point }
        return view.convert(window.convertPoint(fromScreen: point), from: nil)
    }

    package func isInside(_ host: LoomHost) -> Bool {
        guard let view = self as? NSView, let other = host as? NSView else { return false }
        return view.isDescendant(of: other)
    }

    package func postLayoutChange() {
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }
}

package final class LoomMenuMonitor: LoomEventMonitor {
    private var events: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var parent: NSWindow?
    private let enablesMoves: Bool

    package init(over parent: LoomHostWindow?, crossings: Bool, owns: @escaping (LoomHostWindow) -> Bool, handle: @escaping (LoomInputEvent) -> LoomInputEvent?,
                 closeAll: @escaping () -> Void, close: @escaping () -> Void) {
        let parent = parent as? NSWindow
        self.parent = parent
        enablesMoves = parent?.acceptsMouseMovedEvents == false
        if enablesMoves { parent?.acceptsMouseMovedEvents = true }
        var mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .mouseMoved, .scrollWheel]
        if crossings { mask.formUnion([.mouseEntered, .mouseExited]) }
        events = NSEvent.addLocalMonitorForEvents(matching: mask) { handle($0) as? NSEvent }
        let center = NotificationCenter.default
        if let parent {
            let origin = parent.frame.origin
            observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: parent, queue: .main) { [weak parent] _ in
                if let parent, parent.frame.origin != origin { closeAll() }
            })
            observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: parent, queue: .main) { _ in
                if NSApp.keyWindow.map(owns) != true { closeAll() }
            })
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { _ in close() })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in closeAll() })
    }

    package func cancel() {
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if enablesMoves { parent?.acceptsMouseMovedEvents = false }
        parent = nil
    }

    deinit { cancel() }

    package static func followPress(_ event: LoomInputEvent, _ decide: @escaping (_ sameButton: Bool, _ drag: Bool, _ up: Bool) -> (swallows: Bool, ends: Bool)) {
        guard let button = (event as? NSEvent)?.buttonNumber else { return }
        var monitor: Any?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { next in
            let decision = decide(next.buttonNumber == button,
                                  [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(next.type),
                                  [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(next.type))
            if decision.ends {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
            return decision.swallows ? nil : next
        }
    }
}
