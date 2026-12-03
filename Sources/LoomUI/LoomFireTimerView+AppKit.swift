#if os(macOS)
import LoomPlatform

extension LoomFireTimerView {
    public override var isFlipped: Bool { true }

    var scale: CGFloat { max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) }

    public override func layout() {
        super.layout()
        layoutTimer()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        moveTimerToWindow()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rescaleTimer()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        refreshVisibility()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshVisibility()
    }
}
#endif
