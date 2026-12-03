#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomView {
    func observeKeyWindow(_ window: UIWindow?) {
        if textSelection.gestures == nil { textSelection.gestures = LoomTextSelectionGestures(view: self) }
        for o in textSelection.observers { NotificationCenter.default.removeObserver(o) }
        textSelection.observers = []
        guard let window = window else { return }
        for name in [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification] {
            textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refreshSelectionColor()
                self?.refreshSpoilerPlayback()
                self?.syncInactivePause()
            })
        }
        if LoomView.nativeEmojiPlayback {
            for (name, object) in LoomFrameClock.visibilityNotifications(of: window) {
                textSelection.observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    self?.refreshInlinePlayback()
                })
            }
        }
        refreshSpoilerPlayback()
        syncInactivePause()
    }

    func windowShowsContent(_ window: UIWindow) -> Bool {
        LoomFrameClock.shows(window)
    }

    public override func copy(_ sender: Any?) {
        copySelectedText()
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) { return selectedText != nil }
        return super.canPerformAction(action, withSender: sender)
    }

    func writeToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
    }

    func selectWord(at p: CGPoint) -> Bool {
        guard let (e, box, local) = selectableText(at: p), !usesNativeParagraphTextInteraction || !e.style.disabled,
              let range = wordSelection(e, box, at: local) else { return false }
        textSelection.anchor = nil
        textSelection.anchorElement = nil
        textSelection.downLocation = nil
        pressedLink = nil
        setTextSelection(e, range)
        return true
    }
}

final class LoomTextSelectionGestures: NSObject, UIGestureRecognizerDelegate {
    private weak var view: LoomView?
    private var editMenu: UIInteraction?

    init(view: LoomView) {
        self.view = view
        super.init()
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        for recognizer in [hold, doubleTap] {
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view === view
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        if recognizer is UILongPressGestureRecognizer { return view.textSelection.anchorElement != nil }
        return view.selectableText(at: recognizer.location(in: view)) != nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let view else { return }
        let point = recognizer.location(in: view)
        if view.selectWord(at: point) { showMenu(at: point) }
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        guard let view else { return }
        let point = recognizer.location(in: view)
        DispatchQueue.main.async { [weak self] in
            self?.showMenu(at: point)
        }
    }

    private func showMenu(at point: CGPoint) {
        guard let view, let element = view.textSelection.element, view.hasTextSelection(in: element) else { return }
        if let window = view.window, let event = view.contextEvent(at: view.convert(point, to: nil), in: window),
           view.openTextMenu(element, event: event, at: point) { return }
        let responds = view.isFirstResponder || view.becomeFirstResponder()
        if #available(iOS 16.0, *) {
            editMenuInteraction(in: view).presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        } else if responds {
            UIMenuController.shared.showMenu(from: view, rect: CGRect(origin: point, size: .zero))
        }
    }

    @available(iOS 16.0, *)
    private func editMenuInteraction(in view: LoomView) -> UIEditMenuInteraction {
        if let menu = editMenu as? UIEditMenuInteraction { return menu }
        let menu = UIEditMenuInteraction(delegate: nil)
        view.addInteraction(menu)
        editMenu = menu
        return menu
    }
}
#endif
