#if os(iOS)
import LoomPlatform

extension LoomSpriteView {
    var windowVisible: Bool {
        guard let scene = window?.windowScene else { return false }
        return scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        stopObservingVisibility()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let scene = window?.windowScene { observeVisibility([UIScene.didEnterBackgroundNotification, UIScene.didActivateNotification], of: scene) }
        refreshPause()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sizeChanged(to: bounds.size)
    }
}
#endif
