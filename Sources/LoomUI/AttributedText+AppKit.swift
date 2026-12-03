#if os(macOS)
import LoomPlatform

extension LoomAttributedText {
    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1 }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFontSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshFontSmoothing()
    }

    public override func hitTest(_ point: CGPoint) -> NSView? {
        nil
    }

    public override func isAccessibilityElement() -> Bool {
        false
    }
}
#endif
