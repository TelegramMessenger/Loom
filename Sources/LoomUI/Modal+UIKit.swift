#if os(iOS)
import LoomPlatform
import UIKit.UIGestureRecognizerSubclass

extension LoomModalView {
    typealias EffectView = UIVisualEffectView

    static func scale(_ view: UIView) -> CGFloat {
        view.window?.screen.scale ?? UIScreen.main.scale
    }

    static func makeEffect(frame: CGRect) -> UIVisualEffectView {
        let effect = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        effect.frame = frame
        effect.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return effect
    }

    func embed(in effect: UIVisualEffectView) {
        effect.contentView.addSubview(self)
        effect.accessibilityViewIsModal = true
    }

    func configureView() {
        accessibilityViewIsModal = true
    }

    func didFinishClosing() {
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    public override var frame: CGRect {
        get { super.frame }
        set {
            let oldSize = bounds.size
            super.frame = newValue
            if bounds.size != oldSize { didResize(from: oldSize) }
        }
    }

    @discardableResult
    public static func present(_ content: UIView, size: CGSize, in parent: UIView, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> UIView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView {
        if let key {
            for modal in presented.compactMap(\.modal) where modal.key == key && modal.window === parent.window {
                modal.close()
            }
        }
        let modal = prepare(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options)
        modal.show(in: parent, appear: appear, animated: animated)
        return modal
    }

    @discardableResult
    public static func present(_ content: UIView, size: CGSize, for window: UIWindow, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> UIView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView? {
        window.makeKeyAndVisible()
        return present(content, size: size, in: parentViewRedirect?(window) ?? window, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options)
    }

    public func isPresented(in window: UIWindow) -> Bool {
        self.window === window
    }

    func installEventHandlers() {
        guard monitor == nil, removeWindowEscapeHandler == nil, let window else { return }
        if let scene = window.windowScene {
            windowCloseObserver = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification, object: scene, queue: .main) { [weak self] _ in
                self?.close(.noneDelayed(0))
            }
        }
        UIAccessibility.post(notification: .screenChanged, argument: content)
        if options.contains(.redirectMouseAfterClosing) {
            let observer = LoomModalTouchObserver { [weak self] in self?.close() }
            window.addGestureRecognizer(observer)
            monitor = observer
            return
        }
        if let removeHandler = Self.installWindowEscapeHandler?(window, { [weak self] in
            self?.handleEscape()
        }) {
            removeWindowEscapeHandler = removeHandler
            return
        }
        becomeFirstResponder()
    }

    func removeEventHandlers() {
        if let observer = monitor as? UIGestureRecognizer {
            observer.view?.removeGestureRecognizer(observer)
            monitor = nil
        }
        removeWindowEscapeHandler?()
        removeWindowEscapeHandler = nil
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
        if isFirstResponder { resignFirstResponder() }
    }

    public override var canBecomeFirstResponder: Bool { true }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard removeWindowEscapeHandler == nil, !isClosing, isTop, let key = presses.first?.key else {
            return super.pressesBegan(presses, with: event)
        }
        if options.contains(.redirectMouseAfterClosing) {
            close()
            super.pressesBegan(presses, with: event)
        } else if key.keyCode == .keyboardEscape {
            handleEscape()
        } else {
            super.pressesBegan(presses, with: event)
        }
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        redirectedHit(super.hitTest(point, with: event))
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        beginPress(at: touch.location(in: nil), control: false)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        endPress(at: touch.location(in: nil), control: false)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressedOutside = false
    }
}

extension LoomModalView.Container {
    func configureView(shadow: Bool) {
        guard shadow else { return }
        layer.shadowRadius = 20
        layer.shadowColor = LoomColor.black.withAlphaComponent(0.3).cgColor
        layer.shadowOpacity = 1
        layer.shadowOffset = .zero
    }
}

extension LoomModalView.FlippedView {
    override var accessibilityElements: [Any]? {
        get {
            guard let header = accessibilityHeader, header.superview === self else {
                return super.accessibilityElements
            }
            return [header] + subviews.filter { $0 !== header }
        }
        set { super.accessibilityElements = newValue }
    }
}

final class LoomModalTouchObserver: UIGestureRecognizer {
    private let onTouch: () -> Void

    init(_ onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }
}
#endif
