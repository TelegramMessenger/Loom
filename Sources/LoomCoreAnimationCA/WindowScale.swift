import AppKit
import LoomCore
import LoomGeometry

public extension LoomHostWindow {
    var displayColorSpace: CGColorSpace? {
        guard let window = self as? NSWindow else { return nil }
        return window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }
}

package extension NSWindow {
    var loomRasterScale: CGFloat { LoomWindowScale.shared.metrics(for: self).density }
}

package protocol LoomScaledDocument: NSView {
    var scaleController: LoomWindowScale? { get set }
    var isRescaling: Bool { get set }
    var isCommitted: Bool { get }
    var renderPasses: Int { get }
    func prepareScale(_ metrics: LoomInterfaceScale) -> Bool
    func renderAtNewScale()
    func notifyThemeListeners()
}

public final class LoomWindowScale: NSObject {
    public static let shared = LoomWindowScale()
    public static let didChange = Notification.Name("LoomWindowScaleDidChange")
    public static let didLayout = Notification.Name("LoomWindowScaleDidLayout")
    private final class State {
        let documents = NSHashTable<NSView>.weakObjects()
        var scale: LoomWindowScaleState

        init(_ window: NSWindow) {
            scale = LoomWindowScaleState(backing: window.backingScaleFactor)
        }
    }

    private let states = NSMapTable<NSWindow, State>.weakToStrongObjects()
    private var display: ((NSWindow) -> CGRect?)?
    public private(set) var percent = LoomWindowScalePlan.defaultPercent

    package override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(activated), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: nil)
        for event in [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshWindow), name: event, object: nil)
        }
    }

    public func install(on window: NSWindow, percent: Int, display: @escaping (NSWindow) -> CGRect?) {
        self.display = display
        self.percent = percent
        register(window)
    }

    public func setPercent(_ value: Int) {
        guard value != percent else { return }
        percent = value
        refresh()
    }

    public func refresh() {
        apply(states.keyEnumerator().allObjects.compactMap { $0 as? NSWindow })
    }

    public func metrics(for window: NSWindow) -> LoomInterfaceScale {
        (states.object(forKey: window)?.scale ?? LoomWindowScaleState(backing: window.backingScaleFactor)).metrics
    }

    public func setMinimum(_ size: CGSize, for window: NSWindow) {
        guard let state = states.object(forKey: window) else { window.minSize = size; return }
        state.scale.setMinimum(size)
        updateMinimum(window, state: state, available: display?(window)?.size ?? .zero)
    }

    private func updateMinimum(_ window: NSWindow, state: State, available: CGSize) {
        if let size = state.scale.takeMinimum(frame: window.frame.size, maximum: window.maxSize, available: available) { window.minSize = size }
    }

    @objc private func activated(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) == nil, display?(window) != nil else { return }
        register(window)
    }

    @objc private func resized(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let state = states.object(forKey: window),
              state.scale.followsResize else { return }
        resizeContent(window, state: state)
    }

    private func resizeContent(_ window: NSWindow, state: State, from old: CGSize? = nil) {
        guard let root = window.contentView else { return }
        let resize = state.scale.resize(root: root.frame.size, bounds: root.bounds.size, autoresizesSubviews: root.autoresizesSubviews, from: old)
        if let size = resize.bounds { root.setBoundsSize(size) }
        if let size = resize.subviewsFrom { root.resizeSubviews(withOldSize: size) }
        root.needsLayout = true
    }

    @objc private func refreshWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) != nil else { return }
        apply([window])
    }

    private func register(_ window: NSWindow) {
        if states.object(forKey: window) == nil { states.setObject(State(window), forKey: window) }
        apply([window])
    }

    package func attach(_ view: LoomScaledDocument, to window: NSWindow) {
        guard display != nil else { return }
        if states.object(forKey: window) == nil {
            guard display?(window) != nil else { return }
            register(window)
        }
        guard let state = states.object(forKey: window) else { return }
        view.scaleController = self
        state.documents.add(view)
        if view.prepareScale(state.scale.metrics), view.isCommitted { view.renderAtNewScale() }
    }

    private func apply(_ windows: [NSWindow]) {
        LoomLayerTransaction.joinRunLoopCommit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setAnimationDuration(0)
        for window in windows { apply(window) }
        CATransaction.commit()
    }

    private func apply(_ window: NSWindow) {
        guard let state = states.object(forKey: window), let root = window.contentView else { return }
        let available = display?(window) ?? .zero
        let next = LoomInterfaceScale(percent: percent, backing: window.backingScaleFactor, display: available.size)
        guard let previous = state.scale.begin(next) else { return }
        defer { state.scale.end() }
        updateMinimum(window, state: state, available: available.size)
        guard previous != next else { return }
        let documents = state.documents.allObjects.compactMap { $0.window === window ? $0 as? LoomScaledDocument : nil }
        for view in documents { view.isRescaling = true }
        defer { for view in documents { view.isRescaling = false } }
        NotificationCenter.default.post(name: Self.didChange, object: window)
        let pending = documents.compactMap { view -> (LoomScaledDocument, Int)? in
            view.prepareScale(next) ? (view, view.renderPasses) : nil
        }
        if previous.factor != next.factor {
            resizeContent(window, state: state, from: root.bounds.size)
            root.layoutSubtreeIfNeeded()
            NotificationCenter.default.post(name: Self.didLayout, object: window)
            if state.scale.needsAnotherPass(root: root.frame.size) {
                resizeContent(window, state: state)
                root.layoutSubtreeIfNeeded()
            }
        }
        for (view, passes) in pending where view.window === window {
            if view.isCommitted && passes == view.renderPasses { view.renderAtNewScale() }
            view.notifyThemeListeners()
        }
    }
}

package enum LoomLayerWindow {
    package static func of(_ layer: CALayer?) -> NSWindow? {
        var current = layer
        while let layer = current {
            if let view = layer.delegate as? NSView { return view.window }
            current = layer.superlayer
        }
        return nil
    }

    package static func displaySpace(of layer: CALayer?) -> CGColorSpace? {
        let window = of(layer)
        return window?.colorSpace?.cgColorSpace ?? (window?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }

    package static func isShown(_ layer: CALayer?) -> Bool {
        guard let window = of(layer) else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }
}
