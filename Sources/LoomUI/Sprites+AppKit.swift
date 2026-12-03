#if os(macOS)
import LoomPlatform

extension LoomSpriteView {
    var windowVisible: Bool { window.map { $0.occlusionState.contains(.visible) } ?? false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopObservingVisibility()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = window { observeVisibility([NSWindow.didChangeOcclusionStateNotification], of: w) }
        refreshPause()
    }

    override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        sizeChanged(to: newSize)
    }
}
#endif
