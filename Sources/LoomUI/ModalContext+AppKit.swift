#if os(macOS)
import LoomPlatform

public final class LoomModalOverlayPresentation {
    final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private struct Weak {
        weak var presentation: LoomModalOverlayPresentation?
    }

    private static var active: [Weak] = []

    public static var presentationParent: (NSWindow) -> NSWindow? = { _ in nil }

    public let window: NSWindow
    public private(set) weak var sourceWindow: NSWindow?
    public private(set) weak var mainWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private let hostedPresentation: AnyObject?
    private var removeHostedCloseObserver: (() -> Void)?

    public static func resolve(for requested: NSWindow) -> LoomModalOverlayPresentation? {
        active.removeAll { $0.presentation == nil }
        let live = active.compactMap(\.presentation)
        if let existing = live.first(where: { $0.window === requested }) { return existing }
        let source: NSWindow?
        let main: NSWindow
        if let parent = presentationParent(requested) {
            source = requested
            main = parent
        } else {
            main = requested
            let key = NSApp.keyWindow
            source = key.flatMap { presentationParent($0) === requested ? $0 : nil }
        }
        if let existing = live.first(where: { $0.mainWindow === main }), source == nil || existing.sourceWindow === source {
            return existing
        }
        guard let source, source.isVisible else { return nil }
        return LoomModalOverlayPresentation(main: main, source: source)
    }

    public static func adopt(
        window: NSWindow,
        main: NSWindow?,
        source: NSWindow?,
        retaining host: AnyObject,
        observeClosing: (@escaping () -> Void) -> (() -> Void)
    ) -> LoomModalOverlayPresentation {
        active.removeAll { $0.presentation == nil }
        if let existing = active.compactMap(\.presentation).first(where: { $0.hostedPresentation === host && $0.window === window }) {
            return existing
        }
        let presentation = LoomModalOverlayPresentation(window: window, main: main, source: source, host: host)
        presentation.removeHostedCloseObserver = observeClosing { [weak presentation] in
            guard let presentation else { return }
            LoomModalView.dismissAll(in: presentation)
        }
        active.append(Weak(presentation: presentation))
        return presentation
    }

    private init(window: NSWindow, main: NSWindow?, source: NSWindow?, host: AnyObject) {
        self.window = window
        mainWindow = main
        sourceWindow = source
        hostedPresentation = host
    }

    init(main: NSWindow, source: NSWindow) {
        mainWindow = main
        sourceWindow = source
        hostedPresentation = nil
        let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.level = source.level
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.appearance = main.appearance
        window.colorSpace = main.colorSpace
        window.contentView?.wantsLayer = true
        self.window = window
        updateFrame()
        source.addChildWindow(window, ordered: .above)
        LoomModalOverlayPresentation.active.append(Weak(presentation: self))
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: main, queue: .main) { [weak self] _ in
                self?.updateFrame()
            })
        }
        for closing in [main, source] {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: closing, queue: .main) { [weak self] _ in
                guard let self else { return }
                LoomModalView.dismissAll(in: self)
            })
        }
    }

    deinit {
        removeHostedCloseObserver?()
        guard hostedPresentation == nil else { return }
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        if wasKey, let sourceWindow, sourceWindow.isVisible {
            sourceWindow.makeKey()
        }
    }

    public func contains(_ window: NSWindow) -> Bool {
        self.window === window || mainWindow === window || sourceWindow === window
    }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }
}
#endif
