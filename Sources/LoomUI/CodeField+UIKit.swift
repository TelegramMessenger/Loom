#if os(iOS)
import LoomPlatform

extension LoomCodeFieldView: UIKeyInput {
    public override var canBecomeFirstResponder: Bool { true }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutCells()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.displayScale != traitCollection.displayScale { restyle() }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { restyle() }
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard super.hitTest(point, with: event) != nil else { return nil }
        return cell(at: point) != nil ? self : nil
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let i = cell(at: touch.location(in: self)) else { return }
        focus(i)
    }

    @discardableResult
    public override func becomeFirstResponder() -> Bool {
        becomeFocused { super.becomeFirstResponder() }
    }

    @discardableResult
    public override func resignFirstResponder() -> Bool {
        resignFocused { super.resignFirstResponder() }
    }

    public var hasText: Bool { digits.contains { $0 != nil } }

    public func insertText(_ text: String) {
        guard !locked else { return }
        let values = text.compactMap(LoomCodeFieldView.digit)
        if text == "\n" {
            invoke()
        } else if values.isEmpty || values.count != text.count || values.count > digits.count {
            rejectInput()
        } else if values.count > 1, values.count == digits.count {
            insert(values)
        } else {
            for value in values { type(value) }
        }
    }

    public func deleteBackward() {
        guard !locked else { return }
        delete()
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { press in
            guard !locked, let key = press.key, key.modifierFlags.intersection([.command, .control]).isEmpty else { return true }
            switch key.keyCode {
            case .keyboardTab, .keyboardRightArrow: move(right: true, wrap: true)
            case .keyboardLeftArrow: move(right: false, wrap: true)
            default: return true
            }
            return false
        }
        handledPresses.formUnion(presses.subtracting(unhandled))
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    public override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.subtracting(handledPresses)
        if !unhandled.isEmpty { super.pressesChanged(unhandled, with: event) }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func released(_ presses: Set<UIPress>) -> Set<UIPress> {
        let handled = presses.intersection(handledPresses)
        handledPresses.subtract(handled)
        return presses.subtracting(handled)
    }

    public override func paste(_ sender: Any?) {
        guard !locked, let strings = UIPasteboard.general.strings else { return }
        insertPasted(strings)
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) { return !locked && UIPasteboard.general.hasStrings }
        return super.canPerformAction(action, withSender: sender)
    }

    func announceFocus(_ index: Int) {
        UIAccessibility.post(notification: .layoutChanged, argument: axCells[index])
    }

    public override var accessibilityContainerType: UIAccessibilityContainerType {
        get { .semanticGroup }
        set { super.accessibilityContainerType = newValue }
    }

    public override var accessibilityLabel: String? {
        get { label.isEmpty ? nil : label }
        set { super.accessibilityLabel = newValue }
    }

    public override var accessibilityElements: [Any]? {
        get { axCells }
        set { super.accessibilityElements = newValue }
    }
}

final class LoomCodeCellElement: UIAccessibilityElement {
    weak var field: LoomCodeFieldView?
    let index: Int

    init(field: LoomCodeFieldView, index: Int) {
        self.field = field
        self.index = index
        super.init(accessibilityContainer: field)
        isAccessibilityElement = true
    }

    override var accessibilityLabel: String? {
        get { field.map { String(format: $0.digitName, index + 1, $0.digits.count) } }
        set { super.accessibilityLabel = newValue }
    }

    override var accessibilityValue: String? {
        get { field?.cellValue(index) }
        set { super.accessibilityValue = newValue }
    }

    override var accessibilityFrame: CGRect {
        get { field.map { UIAccessibility.convertToScreenCoordinates($0.cellFrame(index), in: $0) } ?? .zero }
        set { super.accessibilityFrame = newValue }
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { field?.isCellFocused(index) == true ? .selected : .none }
        set { super.accessibilityTraits = newValue }
    }

    override func accessibilityActivate() -> Bool {
        guard let field else { return false }
        field.focus(index)
        return true
    }
}
#endif
