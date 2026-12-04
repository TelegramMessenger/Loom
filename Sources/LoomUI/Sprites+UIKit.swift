#if os(iOS)
import LoomPlatform

extension LoomSpriteView {
    var windowVisible: Bool {
        window.map(LoomFrameClock.shows) ?? false
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        stopObservingVisibility()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let w = window { observeVisibility(LoomFrameClock.visibilityNotifications(of: w)) }
        refreshPause()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sizeChanged(to: bounds.size)
    }
}
#endif
