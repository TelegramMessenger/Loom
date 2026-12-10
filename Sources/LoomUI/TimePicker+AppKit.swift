#if os(macOS)
import LoomPlatform

extension LoomTimePickerView {
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func hitTest(_ point: CGPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return field(at: convert(point, from: superview)) != nil ? self : pad
    }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFields()
        CATransaction.commit()
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { redraw() }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = field(at: p) else { return }
        focus(i)
    }

    public override func becomeFirstResponder() -> Bool {
        if focusedField == nil { focusedField = 0 }
        first = true
        defer { redraw() }
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        focusedField = nil
        first = false
        defer { redraw() }
        return super.resignFirstResponder()
    }

    private static let digits: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public override func keyDown(with event: NSEvent) {
        let wasFirst = first
        first = false
        if let d = LoomTimePickerView.digits[event.keyCode] {
            type(d, first: wasFirst)
            return
        }
        switch event.keyCode {
        case 48, 124: move(right: true)
        case 123: move(right: false)
        case 53: window?.makeFirstResponder(nil)
        default: break
        }
    }

    func fieldFrame(_ index: Int) -> CGRect {
        guard index < fieldLayers.count, let window else { return .zero }
        return window.convertToScreen(convert(fieldLayers[index].frame, to: nil))
    }

    func announceFocus(_ index: Int) {
        NSAccessibility.post(element: axFields[index], notification: .focusedUIElementChanged)
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }
    public override func accessibilityLabel() -> String? { label.isEmpty ? names.time : label }
    public override func accessibilityValue() -> Any? { accessibilityTimeValue }
    public override func accessibilityChildren() -> [Any]? { axFields }
}

final class LoomTimePickerPad: NSView {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func isAccessibilityElement() -> Bool { false }
}

final class LoomTimeFieldElement: NSAccessibilityElement {
    weak var picker: LoomTimePickerView?
    let index: Int

    init(picker: LoomTimePickerView, index: Int) {
        self.picker = picker
        self.index = index
        super.init()
        setAccessibilityParent(picker)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .incrementor }
    override func accessibilityLabel() -> String? {
        guard let names = picker?.names.units, index < names.count else { return nil }
        return names[index]
    }
    override func accessibilityValue() -> Any? {
        guard let p = picker, index < p.time.fields.count else { return nil }
        return "\(p.time.fields[index])"
    }
    override func accessibilityFrame() -> CGRect { picker?.fieldFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { picker?.isFieldFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { picker?.focus(index) }
    }
    override func accessibilityPerformIncrement() -> Bool {
        picker?.adjust(index, up: true)
        return true
    }
    override func accessibilityPerformDecrement() -> Bool {
        picker?.adjust(index, up: false)
        return true
    }
}
#endif
