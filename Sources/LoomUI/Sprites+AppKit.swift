#if os(macOS)
import LoomPlatform

extension LoomSpriteView {
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let o = observer {
            NotificationCenter.default.removeObserver(o)
            observer = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                self?.refreshPause()
            }
        }
        refreshPause()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scene?.size = newSize
        refreshPause()
    }

    var windowVisible: Bool { window.map { $0.occlusionState.contains(.visible) } ?? false }
}
#endif
