#if os(macOS)
import LoomPlatform

extension LoomColorPickerView {
    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public override func updateLayer() {
        flush()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    public override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        part = barFrame.contains(location) || pointer.frame.contains(location) ? .brightness : .color
        pick(location, clampX: false)
        emit(force: true)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard part != nil else { return }
        pick(convert(event.locationInWindow, from: nil), clampX: true)
        emit(force: false)
    }

    public override func mouseUp(with event: NSEvent) {
        guard part != nil else { return }
        emit(force: true)
        part = nil
    }

    func configureDrawing() {
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    func applyAccessibilityLabel(_ label: String) {
        if label != (accessibilityLabel() ?? "") { setAccessibilityLabel(label.isEmpty ? nil : label) }
    }
}
#endif
