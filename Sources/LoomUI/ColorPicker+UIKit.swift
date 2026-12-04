#if os(iOS)
import LoomPlatform

extension LoomColorPickerView: LoomDragTracking {
    var scale: CGFloat { window?.screen.scale ?? UIScreen.main.scale }

    func configureDrawing() {
        contentMode = .redraw
    }

    func applyAccessibilityLabel(_ label: String) {
        if label != (accessibilityLabel ?? "") { accessibilityLabel = label.isEmpty ? nil : label }
    }

    public override func display(_ layer: CALayer) {
        flush()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsDisplay()
    }

    func tracksDrag(at point: CGPoint) -> Bool {
        true
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        pressBegan(at: touch.location(in: self))
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        pressMoved(to: touch.location(in: self))
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressEnded()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressEnded()
    }
}
#endif
