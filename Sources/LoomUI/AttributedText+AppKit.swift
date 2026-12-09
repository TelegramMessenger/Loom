#if os(macOS)
import LoomPlatform

extension LoomAttributedText {
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFontSmoothing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshFontSmoothing()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    public override func isAccessibilityElement() -> Bool {
        false
    }
}
#endif
