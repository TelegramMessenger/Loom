#if os(macOS)
import LoomPlatform

extension LoomColorPickerView {
    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    func configureDrawing() {
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    func applyAccessibilityLabel(_ label: String) {
        if label != (accessibilityLabel() ?? "") { setAccessibilityLabel(label.isEmpty ? nil : label) }
    }

    public override func updateLayer() {
        flush()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    public override func setFrameSize(_ newSize: CGSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    public override func mouseDown(with event: NSEvent) {
        pressBegan(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseDragged(with event: NSEvent) {
        pressMoved(to: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        pressEnded()
    }
}
#endif
