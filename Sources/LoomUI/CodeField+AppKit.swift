#if os(macOS)
import LoomPlatform

extension LoomCodeFieldView {
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func layout() {
        super.layout()
        layoutCells()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutCells()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        restyle()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { restyle() }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return cell(at: convert(point, from: superview)) != nil ? self : nil
    }

    public override func mouseDown(with event: NSEvent) {
        guard let i = cell(at: convert(event.locationInWindow, from: nil)) else { return }
        focus(i)
    }

    public override func becomeFirstResponder() -> Bool {
        if focusedCell == nil { focusedCell = firstEmpty ?? max(0, digits.count - 1) }
        defer { restyle() }
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        focusedCell = nil
        defer { restyle() }
        return super.resignFirstResponder()
    }

    private static let digitKeys: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public override func keyDown(with event: NSEvent) {
        guard !locked else { return }
        if !event.modifierFlags.intersection([.command, .control]).isEmpty {
            super.keyDown(with: event)
            return
        }
        if let d = LoomCodeFieldView.digitKeys[event.keyCode] {
            type(d)
            return
        }
        switch event.keyCode {
        case 51: delete()
        case 48, 124: move(right: true, wrap: true)
        case 123: move(right: false, wrap: true)
        case 36, 76: invoke()
        default:
            guard event.characters?.isEmpty == false else { return }
            if let i = focusedCell, i < cells.count { LoomView.addShake(to: cells[i]) }
            NSSound.beep()
        }
    }

    @objc public func paste(_ sender: Any?) {
        guard !locked, let items = NSPasteboard.general.pasteboardItems else { return }
        for item in items {
            let digits = (item.string(forType: .string) ?? "").compactMap { $0.wholeNumberValue }
            guard !digits.isEmpty else { continue }
            insert(digits)
            return
        }
    }

    func screenFrame(_ index: Int) -> CGRect {
        guard index < cells.count, let window else { return .zero }
        return window.convertToScreen(convert(cellFrame(index), to: nil))
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }
    public override func accessibilityLabel() -> String? { label.isEmpty ? nil : label }
    public override func accessibilityValue() -> Any? { code }
    public override func accessibilityChildren() -> [Any]? { axCells }

    func announceFocus(_ index: Int) {
        NSAccessibility.post(element: axCells[index], notification: .focusedUIElementChanged)
    }
}

final class LoomCodeCellElement: NSAccessibilityElement {
    weak var field: LoomCodeFieldView?
    let index: Int

    init(field: LoomCodeFieldView, index: Int) {
        self.field = field
        self.index = index
        super.init()
        setAccessibilityParent(field)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? {
        guard let field else { return nil }
        return String(format: field.digitName, index + 1, field.digits.count)
    }
    override func accessibilityValue() -> Any? { field?.cellValue(index) }
    override func accessibilityFrame() -> NSRect { field?.screenFrame(index) ?? .zero }
    override func isAccessibilityFocused() -> Bool { field?.isCellFocused(index) ?? false }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { field?.focus(index) }
    }
}
#endif
