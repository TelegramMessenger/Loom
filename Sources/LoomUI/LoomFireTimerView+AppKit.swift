#if os(macOS)
import LoomPlatform

extension LoomFireTimerView {
    public override var isFlipped: Bool { true }

    var scale: CGFloat { max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        timer.frame = bounds
        CATransaction.commit()
        timer.resize(bounds.size, scale: scale)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer.rasterSpace = LoomRasterSpace.of(window)
        timer.contentsScale = scale
        timer.resize(bounds.size, scale: scale)
        refreshVisibility()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        timer.contentsScale = scale
        timer.resize(bounds.size, scale: scale)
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
